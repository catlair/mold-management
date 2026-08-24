// Web 版业务数据层：Supabase 直连云端真源（与 Flutter db_service_web.dart / supabase_client.dart 等价）。
// 中文表名 → 英文表名映射与桌面端 supabase.rs / 移动端一致。
import { getSupabase } from './supabaseClient'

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

function tableOf(sheetName: string): string {
  const en = webTableEn[sheetName]
  if (!en) throw new Error(`未配置表映射: ${sheetName}`)
  return en
}

/** 生成并分配下一个全局唯一 ID（调用云端 next_id RPC，跨端唯一）。失败返回 null。 */
export async function webNextId(seqName: string, prefix: string): Promise<string | null> {
  try {
    const res = (await getSupabase().rpc('next_id', { p_seq: seqName, p_prefix: prefix })) as unknown
    const text = res as string | null
    return text && typeof text === 'string' && text.length ? text : null
  } catch {
    return null
  }
}

// 各业务表对应的 ID 序列名与前缀（与桌面端 supabase.rs / 移动端 next_id 调用一致）。
const TABLE_ID_SEQ: Record<string, { seq: string; prefix: string }> = {
  '螺丝规格表': { seq: 'screw_spec_seq', prefix: 'SCREW' },
  '冲头信息表': { seq: 'punch_info_seq', prefix: 'PUNCH' },
  '冲头入库记录': { seq: 'punch_in_seq', prefix: 'PIN' },
  '冲头领用记录': { seq: 'punch_out_seq', prefix: 'POUT' },
  '牙板信息表': { seq: 'die_info_seq', prefix: 'DIE' },
  '牙板入库记录': { seq: 'die_in_seq', prefix: 'DIN' },
  '牙板领用记录': { seq: 'die_out_seq', prefix: 'DOUT' },
  '皮带信息表': { seq: 'belt_info_seq', prefix: 'BELT' },
  '皮带入库记录': { seq: 'belt_in_seq', prefix: 'BIN' },
  '皮带使用记录': { seq: 'belt_usage_seq', prefix: 'BUSE' },
  '主模具信息表': { seq: 'main_mold_info_seq', prefix: 'MM' },
  '主模具入库记录': { seq: 'main_mold_in_seq', prefix: 'MIN' },
  '主模具使用记录': { seq: 'main_mold_usage_seq', prefix: 'MUSE' },
  '剪刀信息表': { seq: 'scissor_info_seq', prefix: 'SCI' },
  '剪刀入库记录': { seq: 'scissor_in_seq', prefix: 'SIN' },
  '剪刀使用记录': { seq: 'scissor_usage_seq', prefix: 'SUSE' },
  '上冲信息表': { seq: 'upper_punch_info_seq', prefix: 'UP' },
  '上冲入库记录': { seq: 'upper_punch_in_seq', prefix: 'UIN' },
  '上冲使用记录': { seq: 'upper_punch_usage_seq', prefix: 'UUSE' },
}

/** 按中文表名申请全局唯一 ID。 */
export async function webNextIdForTable(sheetName: string): Promise<string | null> {
  const cfg = TABLE_ID_SEQ[sheetName]
  if (!cfg) return null
  return webNextId(cfg.seq, cfg.prefix)
}

/** 拉取整表数据（camelCase 列名，值转字符串——与移动端一致）。 */
export async function webGetAll(sheetName: string): Promise<any[]> {
  const en = tableOf(sheetName)
  const { data, error } = await getSupabase().from(en).select('*')
  if (error) throw error
  return (data ?? []).map((row) => normalizeRow(row))
}

/** 拉取单行。 */
export async function webGetById(sheetName: string, id: string): Promise<any | null> {
  const en = tableOf(sheetName)
  const { data, error } = await getSupabase().from(en).select('*').eq('id', id).maybeSingle()
  if (error) throw error
  return data ? normalizeRow(data) : null
}

function normalizeRow(row: Record<string, unknown>): Record<string, string> {
  const out: Record<string, string> = {}
  for (const [k, v] of Object.entries(row)) {
    out[k] = v === null || v === undefined ? '' : String(v)
  }
  return out
}

/** 新增：纯 INSERT（主键冲突抛错，避免覆盖）。 */
export async function webAdd(sheetName: string, item: Record<string, unknown>): Promise<any> {
  const en = tableOf(sheetName)
  const payload: Record<string, unknown> = { ...item }
  payload.updated_at = new Date().toISOString()
  const { data, error } = await getSupabase().from(en).insert(payload).select().single()
  if (error) throw error
  return normalizeRow(data)
}

/** 编辑：按主键 upsert（last-write-wins）。 */
export async function webUpdate(sheetName: string, id: string, data: Record<string, unknown>): Promise<any> {
  const en = tableOf(sheetName)
  const payload: Record<string, unknown> = { ...data, id, updated_at: new Date().toISOString() }
  const { data: result, error } = await getSupabase().from(en).upsert(payload).select().single()
  if (error) throw error
  return normalizeRow(result)
}

/** 删除：按 id 匹配。 */
export async function webDelete(sheetName: string, id: string): Promise<boolean> {
  const en = tableOf(sheetName)
  const { error } = await getSupabase().from(en).delete().eq('id', id)
  if (error) throw error
  return true
}

/** 按字段删除（用于清理关联表等）。 */
export async function webDeleteWhere(sheetName: string, column: string, value: string): Promise<void> {
  const en = tableOf(sheetName)
  const { error } = await getSupabase().from(en).delete().eq(column, value)
  if (error) throw error
}

/** 按字段查询。 */
export async function webQueryWhere(
  sheetName: string,
  column: string,
  value: string,
): Promise<any[]> {
  const en = tableOf(sheetName)
  const { data, error } = await getSupabase().from(en).select('*').eq(column, value)
  if (error) throw error
  return (data ?? []).map(normalizeRow)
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
