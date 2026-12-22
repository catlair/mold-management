// Web 端同步编排：从 Supabase 云端拉取业务表数据填充/更新本地 IndexedDB 持库，
// 对齐移动端 sync_service.dart 的「逐表 updated_at 水位增量」模型 + 桌面端 auto_pull_supabase 的启动同步。
//
// - 首次（无水位）或 force：整表全量拉取 → setTableRows 整表替换，水位 = 该表 max(updated_at)（空表用 epoch）。
// - 已有水位：逐表 select('*').gt('updated_at', 水位) 增量 → upsertTableRows；空拉取不推进水位。
// - 整轮成功后统一推进水位（中途失败重试时不会因水位已推进而漏拉）。
// - 完成：dataVersion++，广播 `mold:data-synced`（供列表页刷新）与 `mold:sync-status`（供 App sync-bar）。
// - 并发保护：isSyncing 标志防止重复触发；瞬时网络错误整轮重试 3 次退避。
import { ref } from 'vue'
import { getSupabase } from './supabaseClient'
import { webTableEn, pushPendingOp } from './crud'
import { getTableRows, setTableRows, upsertTableRows, deleteTableRow, removeRowsWhere, saveSyncBackup } from './cache'
import { getPendingOps, setPendingOps, loadIdMap } from './outbox'

/** 模块级数据版本：同步完成后自增，供 UI 订阅刷新。 */
export const dataVersion = ref(0)

const WATERMARK_PREFIX = 'last_sync_at:'
const EPOCH = '1970-01-01T00:00:00.000Z'
const MAX_RETRY = 3

// 云端无 `id` 列的整表同步表（schema.sql 中主键为各自 camelCase 列名，如 "punchId" text primary key）：
// 不能走 id 排序/水位增量/id 对账（order by id / select id 会报 42703 column does not exist），
// 一律全量拉取 + 按各自主键列分页 + 整表替换本地，且不推进水位（避免误入增量路径）。
const IDLESS_SORT_COL: Record<string, string> = {
  punch_stock: 'punchId',
  die_stock: 'dieId',
  belt_stock: 'beltId',
  main_mold_stock: 'mainMoldId',
  scissor_stock: 'scissorId',
  upper_punch_stock: 'upperPunchId',
}

/** C-5：进行中的同步 Promise，并发触发共享，避免重复执行与「同步 0 条」误报。 */
let syncPromise: Promise<WebSyncResult> | null = null

export interface WebSyncResult {
  total: number
  fullTables: number
  incrementalTables: number
  tableCounts: Record<string, number>
  /** 本次因「本地缺行」被强制全量补齐的表名（诊断用；正常应为空）。 */
  repairedTables?: string[]
}

function readWatermark(tableEn: string): string | null {
  try {
    return localStorage.getItem(WATERMARK_PREFIX + tableEn)
  } catch {
    return null
  }
}

function writeWatermark(tableEn: string, v: string, force = false): void {
  try {
    // C-3：仅允许水位前进，禁止回退（时钟异常 / 增量 max 小于旧水位时保持旧值）。
    // force 场景（整体 force 同步 / 首轮全量）允许重置为当前实际值。
    if (!force) {
      const cur = readWatermark(tableEn)
      if (cur && v < cur) return
    }
    localStorage.setItem(WATERMARK_PREFIX + tableEn, v)
  } catch {
    // 存储不可用时忽略（下次全量即可补齐）
  }
}

function maxUpdatedAt(rows: unknown[]): string {
  let max = EPOCH
  for (const r of rows) {
    const u = (r as Record<string, unknown>)?.updated_at
    if (typeof u === 'string' && u > max) max = u
  }
  return max
}

function toRows(data: unknown[]): unknown[] {
  return data.map((r) => {
    const o: Record<string, string> = {}
    for (const [k, v] of Object.entries(r as Record<string, unknown>)) {
      o[k] = v === null || v === undefined ? '' : String(v)
    }
    return o
  })
}

interface PullResult {
  count: number
  full: boolean
  /** 需要推进的新水位；增量空拉取时为 null（保持旧水位）。 */
  watermark: string | null
  /** 本次因「本地有效行数少于云端」触发的强制全量补齐（本地曾丢行/落后）。 */
  repaired?: boolean
}

const PAGE_SIZE = 1000
// 安全上限：防止异常服务端翻页永远不结束时死循环（远超业务量）
const PAGE_HARD_LIMIT = 200_000

/** 分页拉取整表/增量数据。必须带稳定排序，否则 PostgREST 无序分页会丢行/重复行。 */
async function fetchPagedRows(
  en: string,
  full: boolean,
  watermark: string | null,
  sortCol = 'id',
): Promise<unknown[]> {
  const all: unknown[] = []
  for (let from = 0; from < PAGE_HARD_LIMIT; from += PAGE_SIZE) {
    let q = getSupabase().from(en).select('*')
    if (!full) q = q.gte('updated_at', watermark as string).order('updated_at').order(sortCol)
    else q = q.order(sortCol)
    const { data, error } = await q.range(from, from + PAGE_SIZE - 1)
    if (error) {
      const m = (error as { message?: string }).message || JSON.stringify(error)
      const code = (error as { code?: string }).code
      throw new Error(`[${en}] 云端拉取失败: ${m}${code ? ' [' + code + ']' : ''}`)
    }
    if (data?.length) all.push(...data)
    if (!data || data.length < PAGE_SIZE) break
  }
  return all
}

/**
 * 是否为云端墓碑行（已标记废弃）。云端删除不物理删行，只写 deleted_at，
 * 因此该字段是各端唯一可信的删除信号（与桌面端 Rust `sync_cmds.rs::split_tombstones` 同口径）。
 */
function isTombstone(r: unknown): boolean {
  const v = (r as Record<string, unknown>)?.deleted_at
  return typeof v === 'string' && v.length > 0
}

/**
 * 云端某表的有效行数（deleted_at 为空）。取不到返回 null（调用方跳过一致性校验）。
 * 云端尚未执行软删迁移（无 deleted_at 列）时回退为全表计数。
 */
async function cloudLiveCount(en: string): Promise<number | null> {
  try {
    const q = getSupabase().from(en).select('*', { count: 'exact', head: true }).is('deleted_at', null)
    const { count, error } = await q
    if (!error) return count ?? null
    const alt = await getSupabase().from(en).select('*', { count: 'exact', head: true })
    return alt.error ? null : (alt.count ?? null)
  } catch {
    return null
  }
}

/** 本地持库中的有效行（排除墓碑行；正常情况下持库不该有墓碑行）。 */
async function localLiveCount(cn: string): Promise<number> {
  const rows = (await getTableRows(cn)) as unknown[]
  return rows.filter((r) => !isTombstone(r)).length
}

// 未登录时 Supabase RLS 对 anon 返回「空数据且无错误」，全量拉取会用空表覆盖本地持库、
// 增量对账会清光本地孤儿行——即未登录同步 = 清空本地数据。同步前必须强制校验会话。
async function assertLoggedIn(): Promise<void> {
  const { data } = await getSupabase().auth.getSession()
  if (!data.session?.access_token) {
    throw new Error('未登录，已取消云端同步以保护本地数据（请先登录后再同步）')
  }
}

/** 当前表中存在待同步操作（upsert/delete）的行 id 集合：拉取时云端数据不得覆盖这些行。 */
function pendingIdSet(sheetName: string): Set<string> {
  const ids = new Set<string>()
  for (const op of getPendingOps()) {
    if (op.table === sheetName) ids.add(op.id)
  }
  return ids
}

async function pullTable(cn: string, en: string, force: boolean): Promise<PullResult> {
  // 库存汇总等无 id 表：恒全量整表替换（主键为各自 Id 列），不读/写水位，不做增量
  const sortCol = IDLESS_SORT_COL[en] ?? 'id'
  const alwaysFull = sortCol !== 'id'
  const watermark = alwaysFull ? null : readWatermark(en)
  const full = alwaysFull || force || !watermark
  // 本地有待推送操作的行（含离线新建的 OL- 行）：任何拉取都不得动它们，
  // 否则未推送成功的本地数据会被云端旧数据覆盖（真实事故：67 变 66）
  const pendingIds = pendingIdSet(cn)

  /** 剔除本地待推送行，并按云端墓碑标记把结果分成「有效行 / 已废弃行」。 */
  const split = (raw: unknown[]) => {
    const rows =
      pendingIds.size > 0
        ? raw.filter((r) => !pendingIds.has(String((r as Record<string, unknown>).id)))
        : raw
    return { live: rows.filter((r) => !isTombstone(r)), buried: rows.filter(isTombstone), all: rows }
  }

  /** 全量整表替换：把本地未推送的行（如离线新建的 OL-）合并回来 —— 它们不在云端结果里。 */
  const replaceAll = async (live: unknown[]): Promise<number> => {
    let localPending: unknown[] = []
    if (pendingIds.size > 0) {
      const localRows = (await getTableRows(cn)) as unknown[]
      localPending = localRows.filter((r) =>
        pendingIds.has(String((r as Record<string, unknown>).id)),
      )
    }
    await setTableRows(cn, [...live, ...localPending])
    return live.length + localPending.length
  }

  // 主拉取分页：单请求默认截断 1000 行，截断结果整表替换/水位推进都会永久漏数据
  const allRows = toRows(await fetchPagedRows(en, full, watermark, sortCol))
  const { live, buried } = split(allRows)

  if (full) {
    const count = await replaceAll(live)
    // 无 id 表不推进水位：下轮仍走全量，避免以 id 为锚的增量路径误处理
    return { count, full: true, watermark: alwaysFull ? null : maxUpdatedAt(allRows) }
  }

  if (live.length > 0) {
    await upsertTableRows(cn, live)
  }
  // 应用云端墓碑（deleted_at 非空）→ 删除本地对应行。
  // 这是唯一可信的删除信号；不再使用「云端 id 集合里没有该 id」的推断式对账
  // （历史事故：id 列表不完整时会把大量真实数据当孤儿误删且不可逆）。
  for (const row of buried) {
    const obj = row as Record<string, unknown>
    const key = String(obj[sortCol] ?? obj.id ?? '')
    if (!key) continue
    if (alwaysFull) await removeRowsWhere(cn, sortCol, key)
    else await deleteTableRow(cn, key)
  }

  // 一致性守卫：本地有效行数 < 云端有效行数 = 本地落后（水位已推进但历史行从未拉取，
  // 症状为「同步提示成功 100+ 条、列表只剩最近变动的几行」）→ 忽略水位整表补齐一次。
  if (!alwaysFull) {
    const cloudLive = await cloudLiveCount(en)
    if (cloudLive != null) {
      const localLive = await localLiveCount(cn)
      if (localLive < cloudLive) {
        console.warn(`[sync] ${en} 本地 ${localLive} 行 < 云端 ${cloudLive} 行，判定本地落后，强制全量补齐`)
        const repairedRaw = toRows(await fetchPagedRows(en, true, null, sortCol))
        const repaired = split(repairedRaw).live
        const count = await replaceAll(repaired)
        return { count, full: true, watermark: maxUpdatedAt(repairedRaw), repaired: true }
      }
    }
  }

  // gte 语义：与水位同时间戳的行会重复拉取（upsert 幂等），保证不漏；水位仅前进。
  // 水位必须覆盖墓碑行（allRows 已含），否则下次会重复拉同一批已废弃行。
  return { count: live.length, full: false, watermark: allRows.length > 0 ? maxUpdatedAt(allRows) : null }
}

// 离线待同步队列的有序补推：先主表后关联表，保证外键 OL- 已在 idMap 中换成正式 ID。
const REL_TABLES = new Set([
  '冲头-螺丝规格关联',
  '牙板-螺丝规格关联',
  '主模具-线材关联',
  '剪刀-线材关联',
  '上冲-线材关联',
])

// 补推互斥：并发触发（同步轮内 flush + 手动「推送待同步数据」）串行执行，
// 否则两路各自读到同一批 OL- 行、各取一个正式 ID，云端留下孤儿行。
let flushChain: Promise<unknown> = Promise.resolve()

function flushOfflineQueueExclusive(): Promise<{ flushed: number; remaining: number }> {
  const run = flushChain.then(() => flushOfflineQueue())
  flushChain = run.catch(() => undefined)
  return run
}

async function flushOfflineQueue(): Promise<{ flushed: number; remaining: number }> {
  const ops = getPendingOps()
  if (ops.length === 0) return { flushed: 0, remaining: 0 }
  // 加载历史换号映射（跨会话持久化）：本次队列里指向旧 OL- 的关联行才能正确改写外键
  const idMap = loadIdMap()
  // 主表（非关联）优先，关联表靠后，确保关联行指向的离线主表已先换号
  const sorted = [
    ...ops.filter((o) => !REL_TABLES.has(o.table)),
    ...ops.filter((o) => REL_TABLES.has(o.table)),
  ]
  const remaining: typeof ops = []
  let flushed = 0
  for (const op of sorted) {
    try {
      await pushPendingOp(op, idMap)
      flushed += 1
    } catch {
      remaining.push(op)
    }
  }
  setPendingOps(remaining)
  return { flushed, remaining: remaining.length }
}

/**
 * 执行一轮同步（全量或增量 + 补推离线队列）。
 * @param force 强制全量（默认 false：无水位表全量、有水位表增量）
 */
// 离线模式（PC 端「离线版本」开关，localStorage）：完全离线使用——云端拉取/推送全部跳过，
// 写入照常进离线队列，关闭后统一补推。桌面端由 Rust 侧门控（同语义）。
function offlineModeOn(): boolean {
  try {
    return localStorage.getItem('mold_offline_mode') === 'true'
  } catch {
    return false
  }
}

async function runSyncRound(
  force: boolean,
  onProgress?: (msg: string) => void,
): Promise<WebSyncResult> {
  return (async () => {
    if (offlineModeOn()) {
      window.dispatchEvent(
        new CustomEvent('mold:sync-status', {
          detail: { status: 'skipped', message: '离线模式：云端同步已暂停（本地照常可用）' },
        }),
      )
      throw new Error('离线模式已开启：云端同步已暂停（可在设置中关闭）')
    }
    try {
      // 广播同步开始：页面可据此显示「同步中」提示，避免本地旧数据被误认为最终结果
      window.dispatchEvent(
        new CustomEvent('mold:sync-status', { detail: { status: 'syncing', message: '正在同步' } }),
      )
      // 未登录直接拒绝：任何拉取路径都可能在 RLS 空结果下清空本地持库。
      await assertLoggedIn()
      // 离线快速失败（不给三轮重试空转）：本地读不受影响，写入已在离线队列等补推。
      if (typeof navigator !== 'undefined' && navigator.onLine === false) {
        throw new Error('当前离线：已保存到本地，联网后会自动同步到云端')
      }
      try {
        onProgress?.('同步前备份本地数据…')
        // 每轮同步（含首轮全量/增量）都先快照本地持库：全量覆盖与增量对账都有清库能力，
        // 仅 force 备份覆盖不到「登录后首轮全量覆盖本地旧数据」的场景。
        await saveSyncBackup()
      } catch {
        // 备份失败不阻断同步
      }
      // 先补推本地待同步变更，再拉取云端：顺序反了的话，拉取的云端旧行会
      // 覆盖本地尚未推送成功的修改（表现为「点同步后被改回原样」）。补推失败
      // 不阻断拉取，失败项保留队列，且拉取会跳过这些行（pendingIdSet）。
      try {
        onProgress?.('推送本地待同步变更…')
        await flushOfflineQueueExclusive()
      } catch {
        /* 补推失败不阻断拉取 */
      }
      let result: WebSyncResult | null = null
      let lastError: unknown = null
      // 本次因「本地缺行」被强制全量补齐的表（向用户如实报告，不再静默）
      const repairedTables: string[] = []
      for (let attempt = 0; attempt < MAX_RETRY; attempt++) {
        repairedTables.length = 0 // 重试轮重新统计，避免重复累加
        try {
          onProgress?.('正在从云端同步数据…')
          const tableCounts: Record<string, number> = {}
          const watermarks: Record<string, string> = {}
          const fullTablesSet = new Set<string>()
          let total = 0
          let fullTables = 0
          let incrementalTables = 0
          const entries = Object.entries(webTableEn)
          // 批内并行拉取（每批 6 表）：30+ 张表逐张串行在移动网络下整轮要 60+ 次往返，
          // 批量并行可把整轮时间压缩到接近 RTT×批数；失败整轮重试的语义不变。
          const BATCH = 6
          const failedTables: { cn: string; msg: string }[] = []
          for (let i = 0; i < entries.length; i += BATCH) {
            const batch = entries.slice(i, i + BATCH)
            for (const [cn] of batch) onProgress?.(`正在同步「${cn}」…`)
            const results = (await Promise.all(
              batch.map(async ([cn, en]) => {
                try {
                  return { cn, en, r: await pullTable(cn, en, force) }
                } catch (e) {
                  const msg =
                    e && (e as { message?: string }).message
                      ? (e as { message?: string }).message!
                      : String(e)
                  return { cn, en, err: msg }
                }
              }),
            )) as Array<{ cn: string; en: string; r?: PullResult; err?: string }>
            for (const item of results) {
              if (item.err != null) {
                failedTables.push({ cn: item.cn, msg: item.err })
                continue
              }
              const { cn, en, r } = item
              tableCounts[cn] = r!.count
              total += r!.count
              if (r!.full) {
                fullTables++
                fullTablesSet.add(en)
              } else {
                incrementalTables++
              }
              if (r!.repaired) repairedTables.push(cn)
              if (r!.watermark) watermarks[en] = r!.watermark
            }
          }
          // 整轮成功后统一推进水位，避免中途失败重试时漏拉。
          // C-3：增量表仅允许水位前进；整体 force / 首轮全量表允许重置为当前实际值。
          // 仅对「成功拉取的表」推进水位；失败表不推进，下次可重试补齐。
          for (const [en, wm] of Object.entries(watermarks)) {
            writeWatermark(en, wm, force || fullTablesSet.has(en))
          }
          if (failedTables.length > 0) {
            const summary = failedTables.map((f) => `${f.cn}: ${f.msg}`).join('；')
            lastError = new Error(
              `部分表同步失败（${failedTables.length}/${entries.length}）：${summary}`,
            )
            // 仍有失败表：进入外层重试（重新拉取全部表；成功表走增量更快），不 advance 整轮结果。
            continue
          }
          result = { total, fullTables, incrementalTables, tableCounts }
          lastError = null
          break
        } catch (e) {
          lastError = e
          if (attempt < MAX_RETRY - 1) {
            await new Promise((r) => setTimeout(r, 800 * (attempt + 1)))
          }
        }
      }
      if (lastError) {
        // 原始错误透传到广播与上层：通用文案无法定位环境性问题（壳内 WebView 网络栈差异等）
        const reason = lastError instanceof Error ? lastError.message : String(lastError)
        window.dispatchEvent(
          new CustomEvent('mold:sync-status', {
            detail: { status: 'error', message: `从云端同步失败：${reason}` },
          }),
        )
        throw lastError
      }
      // 同步成功后补推离线期间产生的本地待同步变更（联网即自动上云）。
      try {
        const { flushed, remaining } = await flushOfflineQueueExclusive()
        if (flushed > 0) {
          window.dispatchEvent(
            new CustomEvent('mold:sync-status', {
              detail: {
                status: 'done',
                message: `已补推 ${flushed} 条离线变更${remaining > 0 ? `，${remaining} 条待重试` : ''}`,
              },
            }),
          )
        }
      } catch {
        // 补推失败不阻塞主流程
      }
      dataVersion.value++
      window.dispatchEvent(
        new CustomEvent('mold:data-synced', {
          detail: { total: result!.total, tableCounts: result!.tableCounts, repairedTables },
        }),
      )
      window.dispatchEvent(
        new CustomEvent('mold:sync-status', {
          detail: {
            status: 'done',
            message: `已从云端同步 ${result!.total} 条数据${
              repairedTables.length > 0
                ? `，其中 ${repairedTables.length} 张表检测到本地缺行已全量补齐`
                : ''
            }`,
          },
        }),
      )
      return { ...result!, repairedTables }
    } finally {
      // 无需额外清理：syncPromise 在 await 完成后置空。
    }
  })()
}

/**
 * 从 Supabase 云端同步业务表到本地 IndexedDB 持库。
 * @param opts.force 强制全量（默认 false：无水位表全量、有水位表增量）
 * @param opts.onProgress 进度回调（显示同步进度/表名）
 * @returns 同步统计；已有同步进行中时非 force 请求共享进行中的 Promise，
 *          force 请求则在当前轮结束后补跑一次完整强制同步。
 */
export async function webSyncFromSupabase(opts?: {
  force?: boolean
  onProgress?: (msg: string) => void
}): Promise<WebSyncResult> {
  // C-5：并发触发（登录 + 启动同步 + 手动同步）共享同一 Promise，
  // 避免重复执行空跑或产生「同步 0 条」误报。
  if (syncPromise) {
    if (!opts?.force) return syncPromise
    // force 撞上进行中的同步：不能只返回旧轮结果（可能只是增量），
    // 先等当前轮落定，再完整执行一次强制全量。
    // 多个排队的 force 共享同一轮补跑：先醒来的那个启动新轮并占用 syncPromise，
    // 其余醒来时发现已有进行中的同步则直接共享其结果。
    await syncPromise.catch(() => undefined)
    if (syncPromise) return syncPromise
    syncPromise = runSyncRound(true, opts?.onProgress)
    try {
      return await syncPromise
    } finally {
      syncPromise = null
    }
  }
   syncPromise = runSyncRound(opts?.force ?? false, opts?.onProgress)
  try {
    return await syncPromise
  } finally {
    syncPromise = null
  }
}

/**
 * 仅补推本地待同步队列（不拉取云端）。供「推送待同步数据」手动按钮使用。
 * 若有同步进行中则先等其落定，避免与同步轮内的 flush 并发重复推送同一批 op。
 */
export async function webPushPending(): Promise<{ flushed: number; remaining: number }> {
  if (syncPromise) await syncPromise.catch(() => undefined)
  // 离线模式：不上云，报告队列长度（无 flushed）
  if (offlineModeOn()) return { flushed: 0, remaining: getPendingOps().length }
  return flushOfflineQueueExclusive()
}
