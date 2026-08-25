// Web 版业务数据层：与移动端 db_service_web.dart 一致 —— 本地 IndexedDB 整表持库为读取源，
// Supabase 云端为真源。读取一律走本地库（cache.ts）；写操作云端成功后写透本地；
// 首次/增量同步由 sync.ts 编排填充本地库。桌面端（Tauri）不走此层。
import { getSupabase } from './supabaseClient'
import { getTableRows, upsertTableRows, deleteTableRow, removeRowsWhere } from './cache'
import { enqueuePending, type PendingOp } from './outbox'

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
  try {
    // 加 20s 超时，避免本机网络挂起时无限等待（之前表现为编辑后一直转圈）。
    const { data, error } = await getSupabase()
      .rpc('next_id', { p_seq: seqName, p_prefix: prefix })
      
    if (error) return null
    return typeof data === 'string' && data.length ? data : null
  } catch {
    return null
  }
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

export async function pushPendingOp(
  op: PendingOp,
  idMap: Record<string, string> = {},
): Promise<void> {
  const supabase = getSupabase()
  const en = webTableEn[op.table]
  if (!en) throw new Error(`未配置表映射: ${op.table}`)

  if (op.kind === 'delete') {
    // 离线新增后未同步即删除：云端无此 OL- 行，忽略即可（无需报错）
    if (op.id.startsWith(OFFLINE_ID_PREFIX)) return
    const { error } = await supabase.from(en).delete().eq('id', op.id)
    if (error) throw error
    return
  }

  const row = { ...(op.payload ?? {}) } as Record<string, unknown>
  // 重写外键：离线关联行可能指向离线主表（OL-），替换为已换号的正式 ID
  for (const [k, v] of Object.entries(row)) {
    if (k === 'id') continue
    if (typeof v === 'string' && v.startsWith(OFFLINE_ID_PREFIX) && idMap[v]) row[k] = idMap[v]
  }

  const rowId = typeof row.id === 'string' ? row.id : ''
  if (rowId.startsWith(OFFLINE_ID_PREFIX)) {
    const realId = await webNextIdForTable(op.table)
    if (!realId) throw new Error('云端取号失败，稍后重试')
    const newRow = { ...row, id: realId }
    const { error } = await supabase.from(en).upsert(newRow, { onConflict: 'id' })
    if (error) throw error
    // 本地：用正式 ID 覆盖写入，并删掉旧的 OL- 行，保证本地与云端一致
    await upsertTableRows(op.table, [newRow as Record<string, string>])
    await deleteTableRow(op.table, rowId)
    idMap[rowId] = realId
    return
  }

  const { error } = await supabase.from(en).upsert(row, { onConflict: 'id' })
  if (error) throw error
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

function normalizeRow(row: Record<string, unknown>): Record<string, string> {
  const out: Record<string, string> = {}
  for (const [k, v] of Object.entries(row)) {
    out[k] = v === null || v === undefined ? '' : String(v)
  }
  return out
}

/**
 * 新增：本地优先。在线走云端 next_id 取号、云端成功后写透本地；
 * 离线/取号失败则生成本地离线 ID（OL- 前缀）直接落本地库并登记待同步队列，UI 不卡。
 */
export async function webAdd(sheetName: string, item: Record<string, unknown>): Promise<any> {
  const en = tableOf(sheetName)
  const payload: Record<string, unknown> = { ...item }
  let offline = false
  // 主键缺失时统一走 webNextIdForTable（与 P1-1/Tauri 端 sheet_seq 同口径的 RPC）。
  if (!payload.id) {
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
  if (offline) {
    const row = normalizeRow(payload)
    await upsertTableRows(sheetName, [row])
    enqueuePending({ table: sheetName, kind: 'upsert', id: payload.id as string, payload: row, ts: Date.now() })
    return row
  }
  try {
    const { data, error } = await getSupabase()
      .from(en)
      .insert(payload)
      .select()
      .single()
      
    if (error) throw error
    const row = normalizeRow(data)
    await upsertTableRows(sheetName, [row])
    return row
  } catch (e) {
    // 云端失败/超时：本地落库 + 登记队列，保证离线可写
    const row = normalizeRow(payload)
    await upsertTableRows(sheetName, [row])
    enqueuePending({ table: sheetName, kind: 'upsert', id: row.id as string, payload: row, ts: Date.now() })
    return row
  }
}

/**
 * 编辑：本地优先。云端成功后写透本地；失败/超时/离线则仍落本地库并登记待同步，UI 不卡。
 */
export async function webUpdate(sheetName: string, id: string, data: Record<string, unknown>): Promise<any> {
  const en = tableOf(sheetName)
  const payload: Record<string, unknown> = { ...data, id, updated_at: new Date().toISOString() }
  try {
    const { data: result, error } = await getSupabase()
      .from(en)
      .upsert(payload)
      .select()
      .single()
      
    if (error) throw error
    const row = normalizeRow(result)
    await upsertTableRows(sheetName, [row])
    return row
  } catch (e) {
    // 云端失败/超时：本地落库 + 登记队列，保证离线可改
    const row = normalizeRow(payload)
    await upsertTableRows(sheetName, [row])
    enqueuePending({ table: sheetName, kind: 'upsert', id, payload: row, ts: Date.now() })
    return row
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
 * 删除：本地优先。云端成功后写透本地并级联清理；失败/超时/离线则本地删除 + 登记队列。
 */
export async function webDelete(sheetName: string, id: string): Promise<boolean> {
  const en = tableOf(sheetName)
  try {
    const { error } = await getSupabase()
      .from(en)
      .delete()
      .eq('id', id)
      
    if (error) throw error
    await deleteTableRow(sheetName, id)
  } catch (e) {
    // 离线/失败：本地删除 + 登记队列（联网后补删）
    await deleteTableRow(sheetName, id)
    enqueuePending({ table: sheetName, kind: 'delete', id, ts: Date.now() })
  }
  const rels = CASCADE_BY_TABLE[sheetName]
  if (rels) {
    for (const rel of rels) {
      try {
        await webDeleteWhere(rel.sheet, rel.column, id)
      } catch {
        // 本地清理孤儿行（增量同步时会按云端对账删除多余行）
        await removeRowsWhere(rel.sheet, rel.column, id)
      }
    }
  }
  return true
}

/** 按字段删除（用于清理关联表等）。云端成功后写透本地；失败/离线降级本地。 */
export async function webDeleteWhere(sheetName: string, column: string, value: string): Promise<void> {
  const en = tableOf(sheetName)
  try {
    const { error } = await getSupabase()
      .from(en)
      .delete()
      .eq(column, value)
      
    if (error) throw error
    await removeRowsWhere(sheetName, column, value)
  } catch (e) {
    // 离线/失败：本地清理（增量同步时按云端对账）
    await removeRowsWhere(sheetName, column, value)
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

/** 写操作日志（ts 由云端生成，Unix 秒）。 */
export async function webLogOperation(input: WebOperationLogInput): Promise<void> {
  try {
    const payload: Record<string, unknown> = { ...input }
    // 让云端生成 ts，避免本地时钟偏差。
    delete payload['ts']
    if (!payload.user) payload.user = '匿名用户'
    if (!payload.platform) payload.platform = 'Web'
    if (!payload.device) payload.device = `web-${randomDeviceId()}`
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
