// Web 版业务数据层：与移动端 db_service_web.dart 一致 —— 本地 IndexedDB 整表持库为读取源，
// Supabase 云端为真源。读取一律走本地库（cache.ts）；写操作云端成功后写透本地；
// 首次/增量同步由 sync.ts 编排填充本地库。桌面端（Tauri）不走此层。
import { getSupabase, minimalRest, errText } from './supabaseClient'
import {
  getTableRows,
  upsertTableRows,
  deleteTableRow,
  removeRowsWhere,
  replaceRefsWhere,
} from './cache'
import { enqueuePending, saveIdMap, type PendingOp } from './outbox'
import { webCascadeDeleteScrewAttachments } from './attachments'
import { reportDiagnostics } from '../utils/diagReport'
import { sessionSnapshotForDiag, networkSelfCheck, getPublishableKey, getSupabaseRestUrl } from './supabaseClient'
import { MessagePlugin } from 'tdesign-vue-next'

// 表名映射（与移动端 kTableEn 完全一致，勿改）。
export const webTableEn: Record<string, string> = {
  '螺丝规格表': 'screw_spec',
  '冲头信息表': 'punch_info',
  '冲头入库记录': 'punch_in',
  '冲头领用记录': 'punch_out',
  '冲头-螺丝规格关联': 'punch_screw_rel',
  '冲头库存汇总': 'punch_stock',
  '牙板信息表': 'die_info',
  '牙板入库记录': 'die_in',
  '牙板领用记录': 'die_out',
  '牙板-螺丝规格关联': 'die_screw_rel',
  '牙板库存汇总': 'die_stock',
  '皮带信息表': 'belt_info',
  '皮带入库记录': 'belt_in',
  '皮带使用记录': 'belt_usage',
  '皮带库存汇总': 'belt_stock',
  '主模具信息表': 'main_mold_info',
  '主模具入库记录': 'main_mold_in',
  '主模具使用记录': 'main_mold_usage',
  '主模具-线材关联': 'main_mold_wire_rel',
  '主模具库存汇总': 'main_mold_stock',
  '剪刀信息表': 'scissor_info',
  '剪刀入库记录': 'scissor_in',
  '剪刀使用记录': 'scissor_usage',
  '剪刀-线材关联': 'scissor_wire_rel',
  '剪刀库存汇总': 'scissor_stock',
  '上冲信息表': 'upper_punch_info',
  '上冲入库记录': 'upper_punch_in',
  '上冲使用记录': 'upper_punch_usage',
  '上冲-线材关联': 'upper_punch_wire_rel',
  '上冲库存汇总': 'upper_punch_stock',
  '最近订单': 'recent_orders',
}

/** 中文表名是否存在对应英文表。 */
export function webHasTable(sheetName: string): boolean {
  return sheetName in webTableEn
}

/** 中文表名 → 云端英文表名（整表替换等跨模块操作需要）。 */
export function tableOf(sheetName: string): string {
  const en = webTableEn[sheetName]
  if (!en) throw new Error(`未配置表映射: ${sheetName}`)
  return en
}

/** 生成并分配下一个全局唯一 ID（调用云端 next_id RPC，跨端唯一）。失败/超时返回 null。 */
export async function webNextId(seqName: string, prefix: string): Promise<string | null> {
  // 重试 ×3：壳内（Tauri Android WebView）此 RPC 偶发网络层失败，而新建流程完全
  // 依赖取号——失败即退化为离线 OL- 行，是「新建假成功/被同步清掉」系列事故的触发器。
  let lastErr = ''
  for (let attempt = 0; attempt < 3; attempt++) {
    try {
      const { data, error } = await getSupabase()
        .rpc('next_id', { p_seq: seqName, p_prefix: prefix })
      if (error) {
        lastErr = (error.code ?? '') + ' ' + error.message
      } else if (typeof data === 'string' && data.length) {
        return data
      } else {
        lastErr = 'empty result: ' + JSON.stringify(data).slice(0, 60)
      }
    } catch (e) {
      lastErr = String(e).slice(0, 120)
    }
    if (attempt < 2) await new Promise((r) => setTimeout(r, 400 * (attempt + 1)))
  }
  // 终极兜底：诊断自检已证明壳内「最小头 POST」能通（探针 404 正常返回），
  // 而 supabase-js 带扩展头的同一请求会 Failed to fetch。用与探针完全相同的
  // 最小头形状手发此 RPC——不再依赖 supabase-js 的请求头组合。
  try {
    const session = (await getSupabase().auth.getSession()).data.session
    const r = await fetch(`${getSupabaseRestUrl()}/rest/v1/rpc/next_id`, {
      method: 'POST',
      headers: {
        apikey: getPublishableKey(),
        Authorization: `Bearer ${session?.access_token ?? ''}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ p_seq: seqName, p_prefix: prefix }),
    })
    const text = await r.text()
    if (r.ok && text && text !== 'null') {
      const id = JSON.parse(text)
      if (typeof id === 'string' && id.length) return id
      lastErr = `minimal POST ${r.status}: ${text.slice(0, 60)}`
    } else {
      lastErr = `minimal POST ${r.status}: ${text.slice(0, 80)}`
    }
  } catch (e) {
    lastErr = 'minimal POST ' + String(e).slice(0, 100)
  }
  const selfCheck = await networkSelfCheck().catch(() => 'selfcheck=?')
  reportDiagnostics('write', `next_id RPC failed after retries: ${seqName} err=${lastErr} ${await sessionSnapshotForDiag().catch(() => 'session=?')} ${selfCheck}`)
  return null
}

// 各业务表对应的 ID 序列名与前缀（与桌面端 supabase.rs sheet_seq / 移动端 next_id 调用完全一致，勿改）。
// seq 名即云端 id_sequences.seq_name（=next_id RPC 的 p_seq）；前缀与既有数据（LS/CT/YB…）一致，跨端不撞号。
const TABLE_ID_SEQ: Record<string, { seq: string; prefix: string }> = {
  '螺丝规格表': { seq: 'screw_spec', prefix: 'LS' },
  '冲头信息表': { seq: 'punch', prefix: 'CT' },
  '冲头入库记录': { seq: 'punch_in', prefix: 'CG' },
  '冲头领用记录': { seq: 'punch_out', prefix: 'CL' },
  '冲头-螺丝规格关联': { seq: 'punch_screw_rel', prefix: 'GL' },
  '牙板信息表': { seq: 'die', prefix: 'YB' },
  '牙板入库记录': { seq: 'die_in', prefix: 'YG' },
  '牙板领用记录': { seq: 'die_out', prefix: 'YL' },
  '牙板-螺丝规格关联': { seq: 'die_screw_rel', prefix: 'YL' },
  '皮带信息表': { seq: 'belt', prefix: 'PD' },
  '皮带入库记录': { seq: 'belt_in', prefix: 'PG' },
  '皮带使用记录': { seq: 'belt_usage', prefix: 'PS' },
  '主模具信息表': { seq: 'main_mold', prefix: 'ZM' },
  '主模具入库记录': { seq: 'main_mold_in', prefix: 'ZG' },
  '主模具使用记录': { seq: 'main_mold_usage', prefix: 'ZS' },
  '主模具-线材关联': { seq: 'main_mold_wire_rel', prefix: 'ZL' },
  '剪刀信息表': { seq: 'scissor', prefix: 'JD' },
  '剪刀入库记录': { seq: 'scissor_in', prefix: 'JG' },
  '剪刀使用记录': { seq: 'scissor_usage', prefix: 'JS' },
  '剪刀-线材关联': { seq: 'scissor_wire_rel', prefix: 'JL' },
  '上冲信息表': { seq: 'upper_punch', prefix: 'SC' },
  '上冲入库记录': { seq: 'upper_punch_in', prefix: 'SG' },
  '上冲使用记录': { seq: 'upper_punch_usage', prefix: 'SS' },
  '上冲-线材关联': { seq: 'upper_punch_wire_rel', prefix: 'SL' },
  '最近订单': { seq: 'recent_order', prefix: 'DO' },
}

/** 按中文表名申请全局唯一 ID。 */
export async function webNextIdForTable(sheetName: string): Promise<string | null> {
  const cfg = TABLE_ID_SEQ[sheetName]
  if (!cfg) return null
  return webNextId(cfg.seq, cfg.prefix)
}

// 离线待同步行的推送实现（联网后由 sync 有序编排调用）。
// 关键能力「换号重推」：离线新增的 OL- 临时 ID，在联网后分配正式业务号、
// 重写外键引用、更新本地库，再 upsert 上云；其余行（含离线编辑的正式 ID 行）直接 upsert。
const OFFLINE_ID_PREFIX = 'OL-'

function httpStatusError(action: string, r: { status: number; text: string }): Error {
  const e = new Error(`${action}失败(HTTP ${r.status}): ${r.text.slice(0, 200)}`) as Error & {
    status?: number
  }
  e.status = r.status
  return e
}

/**
 * 云端写入（INSERT/UPDATE，最小头直连）：supabase-js 写请求在壳内稳定 Failed to fetch
 * （扩展头问题），统一走 minimalRest。先 GET 判存在（GET 通道稳定）→ 存在则 PATCH、否则 POST；
 * 写入后以 updated_at 回读校验是否真的写进去了（PostgREST 对 RLS 过滤的 PATCH 返回 200+0 行无错误）。
 */
async function cloudWriteRow(en: string, row: Record<string, unknown>, verifyUpdatedAt = true): Promise<void> {
  const id = String(row.id ?? '')
  if (!id) throw new Error('缺少 id')
  const sentUpdatedAt = typeof row.updated_at === 'string' ? row.updated_at : ''
  const { data: exists } = await getSupabase().from(en).select('id').eq('id', id).maybeSingle()
  if (exists) {
    const { id: _drop, ...patch } = row as Record<string, unknown>
    const r = await minimalRest('PATCH', `/rest/v1/${en}?id=eq.${encodeURIComponent(id)}`, patch)
    if (!r.ok) {
      if (/23505|duplicate/i.test(r.text)) return // 并发已插入，视为成功
      throw httpStatusError('云端更新', r)
    }
    if (verifyUpdatedAt && sentUpdatedAt) {
      // 回读校验：返回的 updated_at 不是本次写入值 → 被 RLS/权限静默过滤
      const { data: back } = await getSupabase().from(en).select('updated_at').eq('id', id).maybeSingle()
      const backAt = back ? String((back as Record<string, unknown>)['updated_at'] ?? '') : ''
      if (back && backAt && Math.abs(Date.parse(backAt) - Date.parse(sentUpdatedAt)) > 4000) {
        throw new Error('云端更新未生效（写入未生效，可能是登录状态/权限问题），请重新登录后再试')
      }
    }
    return
  }
  const r = await minimalRest('POST', `/rest/v1/${en}`, row)
  if (!r.ok) {
    if (/23505|duplicate/i.test(r.text)) {
      // 并发插入冲突：改走更新
      await cloudWriteRow(en, row, verifyUpdatedAt)
      return
    }
    throw httpStatusError('云端新增', r)
  }
}

/**
 * 云端删除（最小头直连）—— **软删除：标记废弃，不物理删除**。
 *
 * 为什么必须软删：物理删除会让「云端已删除」与「本地从未拉到」在拉取结果里完全同形，
 * 各端只能靠「本地有该 id、云端 id 集合里没有」反推删除 —— 一旦云端 id 列表不完整
 * （分页中断 / RLS 静默过滤 / 表名映射异常），就会把大量真实数据当孤儿误删且不可逆。
 * 软删后已废弃行仍留在云端（id 恒在集合内），deleted_at 成为唯一可信的删除信号。
 * 与桌面端 Rust 侧 `supabase.rs::delete_row` 同协议。
 *
 * 返回 true = 该行已确认废弃（或云端本来就没有此行）。
 * 兼容：云端尚未执行软删迁移（无 deleted_at 列，42703/PGRST204）时回退物理删除。
 */
async function cloudDeleteRow(en: string, id: string): Promise<boolean> {
  const stamp = { deleted_at: new Date().toISOString(), deleted_by: 'web' }
  const r = await minimalRest('PATCH', `/rest/v1/${en}?id=eq.${encodeURIComponent(id)}`, stamp)
  if (!r.ok) {
    if (/42703|PGRST204|deleted_at/.test(r.text)) {
      // 云端未跑软删迁移：回退物理删除，保持可删除能力
      console.warn(`[crud] 云端无 deleted_at 列（未执行软删迁移），回退物理删除 ${en}/${id}`)
      const d = await minimalRest('DELETE', `/rest/v1/${en}?id=eq.${encodeURIComponent(id)}`)
      if (!d.ok) throw httpStatusError('云端删除', d)
    } else {
      throw httpStatusError('云端软删除', r)
    }
  }
  // 回读校验：行已不存在（被硬删）或 deleted_at 已写入 → 成功；
  // 行仍在且 deleted_at 为空 = 被 RLS 静默过滤，如实报失败。
  const { data: back, error: backErr } = await getSupabase()
    .from(en)
    .select('id,deleted_at')
    .eq('id', id)
    .maybeSingle()
  if (backErr) {
    // 无 deleted_at 列时只能靠「行是否还在」判断
    const { data: plain } = await getSupabase().from(en).select('id').eq('id', id).maybeSingle()
    return !plain
  }
  if (!back) return true
  return String((back as Record<string, unknown>)['deleted_at'] ?? '').length > 0
}

/**
 * 判断云端写失败是否属于「网络类故障」（可离线入队、联网后补推大概率成功）：
 * - 断网（navigator.onLine=false）/ fetch 网络层 TypeError（DNS、断网、连接被拒）
 * - 请求超时（supabaseClient 的 20s AbortController → AbortError/TimeoutError）
 * - 服务端临时故障：HTTP 5xx / 408（请求超时）/ 429（限流）；PostgREST 对应
 *   SQLSTATE 连接类(08 开头)、资源不足(53)、系统错误(58、XX)、可重试冲突(57014/40001/40P01)。
 * 其余视为客户端错误（400 校验失败、401/403 登录或 RLS 权限、409 主键/约束冲突等）——
 * 这类错误原样入队重试永远不会成功，必须直接向调用方报错。
 */
export function isTransientCloudError(e: unknown): boolean {
  if (typeof navigator !== 'undefined' && navigator.onLine === false) return true
  if (e instanceof TypeError) return true // fetch 网络层失败统一抛 TypeError
  if (typeof e !== 'object' || e === null) return true
  const err = e as { name?: string; message?: string; status?: number; code?: string }
  const name = err.name ?? ''
  if (name === 'AbortError' || name === 'TimeoutError') return true
  if (/failed to fetch|network ?error|load failed|fetch failed/i.test(err.message ?? '')) return true
  if (typeof err.status === 'number' && err.status > 0) {
    return err.status >= 500 || err.status === 408 || err.status === 429
  }
  const code = err.code ?? ''
  if (code) {
    // PostgREST 错误没有 HTTP status，只有 code：SQLSTATE（5 位数字）或 PGRST*。
    if (code.startsWith('PGRST')) {
      return false // PGRST* 均为 API 层请求错误（PGRST301=JWT 过期等），重试无意义
    }
    if (/^\d{5}$/.test(code)) {
      return (
        code.startsWith('08') || // connection_exception 类
        code.startsWith('53') || // insufficient_resources 类
        code.startsWith('58') || // system_error 类
        code.startsWith('XX') || // internal_error 类
        code === '57014' || // query_canceled（服务端超时）
        code === '40001' || // serialization_failure（可重试）
        code === '40P01' // deadlock_detected（可重试）
      )
    }
    return false
  }
  // 无结构化信息的未知异常：保守按网络故障处理（保持旧行为，允许离线入队）
  return true
}

export async function pushPendingOp(
  op: PendingOp,
  idMap: Record<string, string> = {},
): Promise<void> {
  const en = webTableEn[op.table]
  if (!en) throw new Error(`未配置表映射: ${op.table}`)

  if (op.kind === 'delete') {
    // 离线新增后未同步即删除：云端无此 OL- 行，忽略即可（无需报错）
    if (op.id.startsWith(OFFLINE_ID_PREFIX)) return
    const gone = await cloudDeleteRow(en, op.id)
    if (!gone) {
      // 静默过滤（RLS/权限）：抛错让 op 留在队列重试，并上报诊断
      reportDiagnostics('write', `outbox DELETE 0 rows but row exists: ${op.table}/${op.id}`)
      throw new Error(`云端补删未生效（0 行，行仍存在）: ${op.table}/${op.id}`)
    }
    // 离线删除补推成功后，补做云端附件级联清理
    // （webDelete 离线分支故意跳过云端附件清理，防止「记录还在、附件先删」）
    if (op.table === '螺丝规格表') {
      try {
        await webCascadeDeleteScrewAttachments(op.id)
      } catch (e) {
        // 尽力而为：残留的附件元数据/对象下次人工清理
        console.warn(`[crud] 补推删除后清理附件失败 ${op.id}`, e)
      }
    }
    return
  }

  const row = { ...(op.payload ?? {}) } as Record<string, unknown>
  // 重写外键：离线关联行可能指向离线主表（OL-），替换为已换号的正式 ID
  for (const [k, v] of Object.entries(row)) {
    if (k === 'id') continue
    if (typeof v === 'string' && v.startsWith(OFFLINE_ID_PREFIX) && idMap[v]) row[k] = idMap[v]
  }
  // 补推时刷新 updated_at：离线行的原时间戳早于其他设备的水位，原样上云会导致
  // 其他设备增量拉取（gt updated_at 水位）永远看不到该行。UPDATE 场景云端触发器
  // 会覆盖此值，这里主要是覆盖离线新增（INSERT，无触发器）的情况。
  row.updated_at = new Date().toISOString()

  const rowId = typeof row.id === 'string' ? row.id : ''
  if (rowId.startsWith(OFFLINE_ID_PREFIX)) {
    const realId = await webNextIdForTable(op.table)
    if (!realId) throw new Error('云端取号失败，稍后重试')
    const newRow = { ...row, id: realId }
    await cloudWriteRow(en, newRow)
    // 本地：用正式 ID 覆盖写入，并删掉旧的 OL- 行，保证本地与云端一致
    await upsertTableRows(op.table, [newRow as Record<string, string>])
    await deleteTableRow(op.table, rowId)
    // 换号映射立即持久化：后续 flush 会话仍需用它改写指向该 OL- 行的关联外键
    idMap[rowId] = realId
    saveIdMap(idMap)
    // 本地其他表里指向该 OL- 行的外键一并改成正式 ID，避免关联行在本地悬挂（云端已由上面的重写保证）
    await rewriteLocalRefs(op.table, rowId, realId)
    return
  }

  await cloudWriteRow(en, row)
}

// 各业务表的「被引用」关系：子表.外键列 → 本表.id（与 CASCADE_BY_TABLE 同源，另含入库/领用/库存汇总表）。
// OL- 换号后按此重写本地缓存中的引用，保证离线期间建的关联行不悬挂。
const REFERRING_COLUMNS_BY_TABLE: Record<string, { sheet: string; column: string }[]> = {
  '螺丝规格表': [
    { sheet: '冲头-螺丝规格关联', column: 'screwSpecId' },
    { sheet: '牙板-螺丝规格关联', column: 'screwSpecId' },
  ],
  '冲头信息表': [
    { sheet: '冲头-螺丝规格关联', column: 'punchId' },
    { sheet: '冲头入库记录', column: 'punchId' },
    { sheet: '冲头领用记录', column: 'punchId' },
    { sheet: '冲头库存汇总', column: 'punchId' },
  ],
  '牙板信息表': [
    { sheet: '牙板-螺丝规格关联', column: 'dieId' },
    { sheet: '牙板入库记录', column: 'dieId' },
    { sheet: '牙板领用记录', column: 'dieId' },
    { sheet: '牙板库存汇总', column: 'dieId' },
  ],
  '皮带信息表': [
    { sheet: '皮带入库记录', column: 'beltId' },
    { sheet: '皮带使用记录', column: 'beltId' },
    { sheet: '皮带库存汇总', column: 'beltId' },
  ],
  '主模具信息表': [
    { sheet: '主模具入库记录', column: 'mainMoldId' },
    { sheet: '主模具使用记录', column: 'mainMoldId' },
    { sheet: '主模具-线材关联', column: 'mainMoldId' },
    { sheet: '主模具库存汇总', column: 'mainMoldId' },
  ],
  '剪刀信息表': [
    { sheet: '剪刀入库记录', column: 'scissorId' },
    { sheet: '剪刀使用记录', column: 'scissorId' },
    { sheet: '剪刀-线材关联', column: 'scissorId' },
    { sheet: '剪刀库存汇总', column: 'scissorId' },
  ],
  '上冲信息表': [
    { sheet: '上冲入库记录', column: 'upperPunchId' },
    { sheet: '上冲使用记录', column: 'upperPunchId' },
    { sheet: '上冲-线材关联', column: 'upperPunchId' },
    { sheet: '上冲库存汇总', column: 'upperPunchId' },
  ],
}

/** 尽力而为地重写本地缓存里指向 oldId 的外键（单表失败不影响整体换号流程）。 */
async function rewriteLocalRefs(sheetName: string, oldId: string, newId: string): Promise<void> {
  for (const ref of REFERRING_COLUMNS_BY_TABLE[sheetName] ?? []) {
    try {
      await replaceRefsWhere(ref.sheet, ref.column, oldId, newId)
    } catch (e) {
      console.warn(`[crud] 换号后本地引用改写失败 ${ref.sheet}.${ref.column}: ${oldId} → ${newId}`, e)
    }
  }
}

/** 拉取整表数据（camelCase 列名，值转字符串——与移动端一致）。一律读本地持库，不回源 Supabase。 */
export async function webGetAll(sheetName: string): Promise<any[]> {
  tableOf(sheetName) // 校验表名（不存在的表名立即报错）
  return (await getTableRows(sheetName)) as any[]
}

/** 拉取单行。从本地持库按 id 过滤，未命中返回 null（不触发网络）。 */
export async function webGetById(sheetName: string, id: string): Promise<any | null> {
  tableOf(sheetName)
  const rows = (await getTableRows(sheetName)) as any[]
  return rows.find((r) => r && String(r.id) === String(id)) ?? null
}

/**
 * 写入口归一：TDesign 单选 Select 点「清除」后 v-model 变成 undefined
 * （tdesign select 的 onClear 执行 setInnerValue(void 0)），JSON 序列化会丢掉 undefined 键，
 * 导致 PATCH/INSERT 不含该列、清空对该字段无效（典型现象：清空客户名保存后客户还在）。
 * 统一归一为空串，与 normalizeRow、桌面端 normalizeWriteData 三者口径一致。
 */
function normalizeWritePayload(row: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {}
  for (const [k, v] of Object.entries(row)) out[k] = v === undefined || v === null ? '' : v
  return out
}

function normalizeRow(row: Record<string, unknown>): Record<string, string> {
  const out: Record<string, string> = {}
  for (const [k, v] of Object.entries(row)) {
    out[k] = v === null || v === undefined ? '' : String(v)
  }
  return out
}

// ========== 业务唯一键查重（与桌面端 excel.rs business_unique_key 同口径，防止双轨行为漂移） ==========

function normalizeText(value: string): string {
  return Array.from(value)
    .map((ch) => {
      if (ch === '　') return ' '
      if (ch === '、') return ','
      const code = ch.codePointAt(0)!
      if (code >= 0xff01 && code <= 0xff5e) return String.fromCharCode(code - 0xfee0)
      return ch.toLowerCase()
    })
    .filter((ch) => !/\s/.test(ch))
    .join('')
}

function normalizeDimension(value: string): string {
  let normalized = normalizeText(value)
    .replaceAll('×', 'x')
    .replaceAll('＊', 'x')
    .replaceAll('*', 'x')
    .replaceAll('φ', '')
  for (const suffix of ['毫米', 'mm']) {
    if (normalized.endsWith(suffix)) {
      normalized = normalized.slice(0, -suffix.length)
      break
    }
  }
  const number = Number(normalized)
  if (Number.isFinite(number)) {
    return Number.isInteger(number) ? String(number) : String(number)
  }
  return normalized
}

function normalizePunchName(value: string): string {
  const normalized = normalizeText(value)
  const digits = normalized.match(/^\d+/)?.[0] ?? ''
  if (digits.length > 0 && digits.length < normalized.length) {
    const letter = normalized[digits.length]
    if (['p', 'b', 't', 'f', 'x', 'r'].includes(letter)) {
      const suffix = normalized.slice(digits.length + 1)
      if (suffix === '' || suffix === '特') {
        return `jm${letter}m${digits}${suffix}`
      }
    }
  }
  return normalized
}

// wasm 优先：归一化/唯一键规则已下沉 mold_core::dedup（与桌面端 Rust 共用同一份实现），
// wasm 加载失败（极端环境）时回退下方 TS 手抄实现。
let dedupWasm: Promise<{ business_unique_key: (sheet: string, record: string) => string } | null> | null = null
function loadDedupWasm() {
  if (!dedupWasm) {
    dedupWasm = import(`../../../core/pkg/mold_core.js`)
      .then(async (m) => { await (m as any).default?.(); return m as { business_unique_key: (sheet: string, record: string) => string } })
      .catch(() => null)
  }
  return dedupWasm
}

async function businessUniqueKeyOf(sheetName: string, record: Record<string, unknown>): Promise<string | null> {
  const wasm = await loadDedupWasm()
  if (wasm) {
    try {
      const key = wasm.business_unique_key(sheetName, JSON.stringify(record))
      return key || null
    } catch {
      // wasm 调用失败回退 TS
    }
  }
  return tsBusinessUniqueKey(sheetName, record)
}

function tsBusinessUniqueKey(sheetName: string, record: Record<string, unknown>): string | null {
  const f = (k: string) => String(record[k] ?? '')
  switch (sheetName) {
    case '冲头信息表':
      return [normalizePunchName(f('name')), normalizeDimension(f('spec')), normalizeText(f('material'))].join('|')
    case '牙板信息表':
      return [normalizeText(f('name')), normalizeText(f('machineType')), normalizeDimension(f('wireDiameter'))].join('|')
    default:
      return null
  }
}

/**
 * 业务唯一键查重（新增/编辑共用，与桌面端 ensure_unique_record 同语义）。
 * 冲突时抛 Error（消息含 DUPLICATE_RECORD 标记与既有行 id），调用方按需转提示。
 */
async function ensureUniqueRecord(
  sheetName: string,
  candidate: Record<string, unknown>,
  excludeId?: string,
): Promise<void> {
  const candidateKey = await businessUniqueKeyOf(sheetName, candidate)
  if (!candidateKey) return
  const rows = (await getTableRows(sheetName)) as Record<string, unknown>[]
  let existing: Record<string, unknown> | undefined
  for (const row of rows) {
    if (String(row?.id ?? '') === String(excludeId ?? '')) continue
    if ((await businessUniqueKeyOf(sheetName, row)) === candidateKey) {
      existing = row
      break
    }
  }
  if (existing) {
    throw new Error(`DUPLICATE_RECORD|${sheetName === '冲头信息表' ? '冲头' : '牙板'}|${existing.id}`)
  }
}

// 云端成功后的本地写透：IndexedDB 失败时不得推翻已成功的云端写入（云端是真源），
// 只上报诊断并提示用户（本地缓存与云端的差异会在下次全量同步时自动对齐）。
async function localWriteThrough(fn: () => Promise<void>, what: string): Promise<void> {
  try {
    await fn()
  } catch (e) {
    const snap = await sessionSnapshotForDiag().catch(() => 'session=?')
    reportDiagnostics('write', `local write-through failed (cloud ok): ${what} err=${String(e).slice(0, 120)} ${snap}`)
    MessagePlugin.warning('已保存到云端，但本地缓存写入失败（点「强制刷新」可修复显示）')
  }
}

let warnQueuedShownAt = 0
/** 「仅存本地未上云」的统一提醒：可手动关闭、4.5s 自动消失。
 *  离线新建主表 + 级联关联会在同一瞬间连续多次入队，必须合并只弹一条，
 *  否则一次保存会叠出好几条 toast；连续提示间隔 >1.6s 才允许再次弹出。 */
function warnQueuedLocal(): void {
  const now = Date.now()
  if (now - warnQueuedShownAt < 1600) return
  warnQueuedShownAt = now
  MessagePlugin.warning({
    content: '已保存到本机，尚未上云（离线），联网后自动补推',
    duration: 4500,
    closeBtn: true,
  })
}

/** 当前是否已登录（有 Supabase 会话）。未登录（「先不登录」浏览模式）时写操作等同离线：本地落库+入队，登录后补推。 */
async function hasSession(): Promise<boolean> {
  try {
    const { data } = await getSupabase().auth.getSession()
    return !!data.session?.access_token
  } catch {
    return false
  }
}

/**
 * 新增：本地优先。在线走云端 next_id 取号、云端成功后写透本地；
 * 离线/取号失败则生成本地离线 ID（OL- 前缀）直接落本地库并登记待同步队列，UI 不卡。
 */
export async function webAdd(sheetName: string, item: Record<string, unknown>): Promise<any> {
  const en = tableOf(sheetName)
  const payload: Record<string, unknown> = normalizeWritePayload(item)
  let offline = false
  // 未登录（先不登录浏览模式）：云端写必被 RLS 拒绝（401），等同离线——本地落库+入队，登录后补推
  if (!(await hasSession())) offline = true
  // 主键缺失时统一走 webNextIdForTable（与 P1-1/Tauri 端 sheet_seq 同口径的 RPC）。
  if (offline) {
    const cfg = TABLE_ID_SEQ[sheetName]
    const prefix = cfg?.prefix ?? 'OL'
    payload.id = `OL-${prefix}-${Date.now()}-${Math.floor(Math.random() * 1e6)}`
  } else if (!payload.id) {
    const id = await webNextIdForTable(sheetName)
    if (!id) {
      // 离线：生成本地离线 ID，落本地 + 登记队列（联网后增量同步补推）
      const cfg = TABLE_ID_SEQ[sheetName]
      const prefix = cfg?.prefix ?? 'OL'
      payload.id = `OL-${prefix}-${Date.now()}-${Math.floor(Math.random() * 1e6)}`
      offline = true
    } else {
      payload.id = id
    }
  }
  payload.updated_at = new Date().toISOString()
  // 业务唯一键查重（与桌面端同口径）：冲头/牙板重名同规格直接拒绝，双轨行为一致
  await ensureUniqueRecord(sheetName, payload)
  if (offline) {
    const row = normalizeRow(payload)
    await upsertTableRows(sheetName, [row])
    enqueuePending({ table: sheetName, kind: 'upsert', id: payload.id as string, payload: row, ts: Date.now() })
    const snap0 = await sessionSnapshotForDiag().catch(() => 'session=?')
    reportDiagnostics('write', `INSERT offline(next_id failed): ${sheetName}/${payload.id} ${snap0}`)
    warnQueuedLocal()
    // _queued 标记：告诉调用方「只存本机未上云」，UI 据此不得提示“已创建成功”
    return { ...row, _queued: true } as any
  }
  try {
    // 最小头直连写：绕开壳内 supabase-js 写请求故障；写后经 GET 回读权威行
    await cloudWriteRow(en, payload)
    let row: Record<string, string>
    try {
      const { data, error } = await getSupabase()
        .from(en)
        .select('*')
        .eq('id', payload.id)
        .single()
      if (error) throw error
      row = normalizeRow(data)
    } catch {
      // GET 回读失败（弱网）：以本地 payload 为准，写本身已成功
      row = normalizeRow(payload)
    }
    await localWriteThrough(() => upsertTableRows(sheetName, [row]), `add ${sheetName}/${row.id}`)
    return row
  } catch (e) {
    if (!isTransientCloudError(e)) {
      // 客户端错误（400 校验失败 / 401·403 RLS 权限 / 409 主键冲突等）：
      // 入队重试永远不成功，直接抛给调用方（保持主键冲突必须报错的语义）
      throw e instanceof Error ? e : new Error(`云端新增失败: ${String(e)}`)
    }
    // 网络故障/服务端临时错误：本地落库 + 登记队列，保证离线可写。
    // 上报诊断（含会话快照）+ 明确提示「未上云」——不能让用户以为已成功同步。
    const row = normalizeRow(payload)
    await upsertTableRows(sheetName, [row])
    enqueuePending({ table: sheetName, kind: 'upsert', id: row.id as string, payload: row, ts: Date.now() })
    const snap = await sessionSnapshotForDiag().catch(() => 'session=?')
    reportDiagnostics('write', `INSERT network-failed queued: ${sheetName}/${row.id} err=${errText(e).slice(0, 160)} ${snap}`)
    warnQueuedLocal()
    return { ...row, _queued: true } as any
  }
}

/**
 * 编辑：本地优先。云端成功后写透本地；失败/超时/离线则仍落本地库并登记待同步，UI 不卡。
 */
export async function webUpdate(sheetName: string, id: string, data: Record<string, unknown>): Promise<any> {
  const en = tableOf(sheetName)
  // 清空的字段须以空串提交：undefined 键在 JSON 序列化时被丢弃 → PATCH 不含该列 → 清空无效
  const clean = normalizeWritePayload(data)
  const payload: Record<string, unknown> = { ...clean, id, updated_at: new Date().toISOString() }
  // 业务唯一键查重（与桌面端同口径）：以「现有行 + 本次编辑字段」合并后比对，排除自身 id
  const existing = await webGetById(sheetName, id)
  if (existing) await ensureUniqueRecord(sheetName, { ...existing, ...clean }, id)
  // 未登录（先不登录浏览模式）：云端写必被 RLS 拒绝（401），等同离线——本地落库+入队，登录后补推
  if (!(await hasSession())) {
    const row = normalizeRow(payload)
    await upsertTableRows(sheetName, [row])
    enqueuePending({ table: sheetName, kind: 'upsert', id, payload: row, ts: Date.now() })
    warnQueuedLocal()
    return { ...row, _queued: true } as any
  }
  try {
    // 最小头直连写（见 cloudWriteRow）；cloudWriteRow 内部含 updated_at 回读校验，
    // RLS/权限静默过滤会如实抛错，不再把「没写进去」当成功
    await cloudWriteRow(en, payload)
    let row: Record<string, string>
    try {
      const { data, error } = await getSupabase()
        .from(en)
        .select('*')
        .eq('id', id)
        .single()
      if (error) throw error
      row = normalizeRow(data)
    } catch {
      row = normalizeRow(payload)
    }
    await localWriteThrough(() => upsertTableRows(sheetName, [row]), `update ${sheetName}/${id}`)
    return row
  } catch (e) {
    if (!isTransientCloudError(e)) {
      // 客户端错误（400 校验失败 / 401·403 RLS 权限 / 409 冲突等）：直接报错，不入队
      throw e instanceof Error ? e : new Error(`云端更新失败: ${String(e)}`)
    }
    // 网络故障/服务端临时错误：本地落库 + 登记队列，保证离线可改
    const row = normalizeRow(payload)
    await upsertTableRows(sheetName, [row])
    enqueuePending({ table: sheetName, kind: 'upsert', id, payload: row, ts: Date.now() })
    const snap2 = await sessionSnapshotForDiag().catch(() => 'session=?')
    reportDiagnostics('write', `UPDATE network-failed queued: ${sheetName}/${id} err=${errText(e).slice(0, 160)} ${snap2}`)
    warnQueuedLocal()
    return { ...row, _queued: true } as any
  }
}

// 删除主记录时级联清理的关联表（与本地 Tauri 端 records.rs delete_record 保持一致）。
// column 为云端 camelCase 外键列名。
const CASCADE_BY_TABLE: Record<string, { sheet: string; column: string }[]> = {
  '螺丝规格表': [
    { sheet: '冲头-螺丝规格关联', column: 'screwSpecId' },
    { sheet: '牙板-螺丝规格关联', column: 'screwSpecId' },
  ],
  '冲头信息表': [{ sheet: '冲头-螺丝规格关联', column: 'punchId' }],
  '牙板信息表': [{ sheet: '牙板-螺丝规格关联', column: 'dieId' }],
  '主模具信息表': [{ sheet: '主模具-线材关联', column: 'mainMoldId' }],
  '剪刀信息表': [{ sheet: '剪刀-线材关联', column: 'scissorId' }],
  '上冲信息表': [{ sheet: '上冲-线材关联', column: 'upperPunchId' }],
}

/**
 * 删除：本地优先。云端成功后写透本地并级联清理；网络故障/离线则本地删除 + 登记队列；
 * 客户端错误（如 RLS 拒绝）不入队、不动本地数据，返回 false。
 */
export async function webDelete(sheetName: string, id: string): Promise<boolean> {
  const en = tableOf(sheetName)
  // 未登录（先不登录浏览模式）：云端写必被 RLS 拒绝（401），等同离线——本地删除+登记补删队列
  if (!(await hasSession())) {
    await deleteTableRow(sheetName, id)
    enqueuePending({ table: sheetName, kind: 'delete', id, ts: Date.now() })
    warnQueuedLocal()
    return true
  }
  // 云端主记录是否删除成功：只有成功后才允许级联清理关联与云端附件。
  // 离线/网络故障时云端主记录仍在——若此时清云端附件，会出现
  // 「记录还在、附件先被删光」的跨端数据不一致（真实事故：附件无法恢复）。
  let cloudDeleted = false
  try {
    // 最小头直连删除 + GET 回读校验：行仍存在 = 被 RLS 静默过滤，如实报失败；
    // 云端已无此行（其他端已删）视为成功。不再依赖 Prefer count（壳内写请求故障源）。
    const gone = await cloudDeleteRow(en, id)
    if (!gone) {
      reportDiagnostics('write', `DELETE 0 rows but row exists: ${sheetName}/${id}`)
      console.error(`[crud] 云端删除未生效（0 行，行仍存在）${sheetName}/${id}`)
      return false
    }
    cloudDeleted = true
    await localWriteThrough(() => deleteTableRow(sheetName, id), `delete ${sheetName}/${id}`)
  } catch (e) {
    if (!isTransientCloudError(e)) {
      // 客户端错误（401/403 权限、400 参数等）：入队补删永远不会成功，报告失败
      console.error(`[crud] 云端删除被拒绝 ${sheetName}/${id}`, e)
      return false
    }
    // 离线/网络故障：本地删除 + 登记队列（联网后补删；
    // 附件级联延迟到 pushPendingOp 补删成功后执行）
    await deleteTableRow(sheetName, id)
    enqueuePending({ table: sheetName, kind: 'delete', id, ts: Date.now() })
    warnQueuedLocal()
    const snap3 = await sessionSnapshotForDiag().catch(() => 'session=?')
    reportDiagnostics('write', `DELETE network-failed queued: ${sheetName}/${id} err=${String(e).slice(0, 120)} ${snap3}`)
    warnQueuedLocal()
  }
  if (cloudDeleted) {
    const rels = CASCADE_BY_TABLE[sheetName]
    if (rels) {
      for (const rel of rels) {
        // webDeleteWhere 内部处理离线入队（P1：此前离线时只清本地不入队，
        // 云端关联行会被下轮增量同步拉回——主记录已删、关联行复活成孤儿）
        await webDeleteWhere(rel.sheet, rel.column, id)
      }
    }
    if (sheetName === '螺丝规格表') {
      // 对齐桌面端 records.rs delete_for_screw：级联清理附件元数据与 Storage 对象。
      try {
        await webCascadeDeleteScrewAttachments(id)
      } catch (e) {
        // 尽力而为：附件清理失败不阻断删除流程
        console.warn(`[crud] 清理螺丝规格附件失败 ${id}`, e)
      }
    }
  }
  return true
}

/** 按字段删除（用于清理关联表等）。云端成功后写透本地；离线/网络故障降级本地 + 逐行登记补删队列。 */
export async function webDeleteWhere(sheetName: string, column: string, value: string): Promise<void> {
  const en = tableOf(sheetName)
  try {
    // 最小头直连（按列软删除）；shell 内 supabase-js 写请求不可用。
    // 软删理由同 cloudDeleteRow：物理删除会让「云端已删」与「本地缺行」不可区分。
    const stamp = { deleted_at: new Date().toISOString(), deleted_by: 'web' }
    const r = await minimalRest(
      'PATCH',
      `/rest/v1/${en}?${column}=eq.${encodeURIComponent(value)}`,
      stamp,
    )
    if (!r.ok) {
      if (/42703|PGRST204|deleted_at/.test(r.text)) {
        console.warn(`[crud] 云端无 deleted_at 列（未执行软删迁移），回退物理删除 ${en}.${column}`)
        const d = await minimalRest(
          'DELETE',
          `/rest/v1/${en}?${column}=eq.${encodeURIComponent(value)}`,
        )
        if (!d.ok) throw httpStatusError('云端删除', d)
      } else {
        throw httpStatusError('云端软删除', r)
      }
    }
    await localWriteThrough(() => removeRowsWhere(sheetName, column, value), `deleteWhere ${sheetName}.${column}=${value}`)
  } catch (e) {
    if (!isTransientCloudError(e)) {
      // 客户端错误（RLS 拒绝等）：只清本地（云端行仍在，增量同步会拉回，可人工处理）
      console.error(`[crud] 云端按列删除被拒绝 ${sheetName}.${column}=${value}`, e)
      await removeRowsWhere(sheetName, column, value)
      return
    }
    // 离线/网络故障：本地清理 + 逐行登记补删队列（P1：此前只清本地不入队，
    // 云端关联行会被下轮增量同步拉回本地，主记录已删却出现孤儿关联行）
    const rows = (await webQueryWhere(sheetName, column, value)) as any[]
    await removeRowsWhere(sheetName, column, value)
    for (const r of rows) {
      if (r?.id) {
        enqueuePending({ table: sheetName, kind: 'delete', id: String(r.id), ts: Date.now() })
      }
    }
  }
}

/** 按字段查询。从本地持库过滤（与读取一致，不触发网络）。 */
export async function webQueryWhere(
  sheetName: string,
  column: string,
  value: string,
): Promise<any[]> {
  tableOf(sheetName)
  const rows = (await getTableRows(sheetName)) as any[]
  return rows.filter((r) => r && String(r[column]) === String(value))
}

// ========== 系统设置（浏览器本地存储实现，无需云端 system_settings 表） ==========
// allow_delete / die_machine_types / punch_specs 等属于本机偏好配置，与 Tauri 端
// 本地 SQLite 的 system_settings 等价——直接存浏览器 localStorage 即可，不依赖 Supabase。

const SETTINGS_PREFIX = 'mold_system_'

// 与 src-tauri/src/app_config.rs 的默认值保持一致，保证下拉初始非空。
const WEB_SETTING_DEFAULTS: Record<string, string> = {
  die_machine_types: JSON.stringify(['003', '3/16', '1/4', '6R']),
  punch_specs: JSON.stringify(['12*15', '14*15', '18*18']),
}

export interface WebSystemSetting {
  key: string
  value: string
}

/** 读取单个系统设置（不存在返回默认值或 null）。 */
export async function webGetSetting(key: string): Promise<string | null> {
  try {
    const stored = localStorage.getItem(SETTINGS_PREFIX + key)
    if (stored !== null) return stored
  } catch {
    // 隐私模式 / 存储不可用时忽略，回退默认值
  }
  return WEB_SETTING_DEFAULTS[key] ?? null
}

/** 写入单个系统设置（本地覆盖默认值）。 */
export async function webSetSetting(key: string, value: string): Promise<void> {
  try {
    localStorage.setItem(SETTINGS_PREFIX + key, value)
  } catch {
    // 忽略存储失败
  }
}

/** 批量读取多个设置。 */
export async function webGetSettings(keys: string[]): Promise<Record<string, string>> {
  const out: Record<string, string> = {}
  for (const k of keys) {
    const v = await webGetSetting(k)
    if (v !== null) out[k] = v
  }
  return out
}

// ========== 操作日志（operation_log 表） ==========

export interface WebOperationLogInput {
  table_name: string
  operation: 'add' | 'update' | 'delete' | 'import'
  record_id: string
  summary: string
  user?: string
  platform?: string
  device?: string
}

/** 写操作日志（ts 由云端生成，Unix 秒）。云端列名为驼峰（tableName/recordId），此处做键名映射。 */
export async function webLogOperation(input: WebOperationLogInput): Promise<void> {
  try {
    const payload: Record<string, unknown> = {
      tableName: input.table_name,
      operation: input.operation,
      recordId: input.record_id,
      summary: input.summary,
    }
    // 让云端生成 ts，避免本地时钟偏差。
    if (!input.user) payload.user = '匿名用户'
    else payload.user = input.user
    payload.platform = input.platform || 'Web'
    payload.device = input.device || randomDeviceId()
    await getSupabase().from('operation_log').insert(payload)
  } catch {
    // 日志写失败不影响业务
  }
}

function randomDeviceId(): string {
  try {
    let id = localStorage.getItem('mold-web-device-id')
    if (!id) {
      id = `web-${Math.random().toString(16).slice(2)}${Date.now().toString(16)}`
      localStorage.setItem('mold-web-device-id', id)
    }
    return id
  } catch {
    return 'web-unknown'
  }
}
