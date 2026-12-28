// 桌面端数据层（纯本地）：所有读写走 Tauri invoke → Rust 本地 SQLite。
// 本版本已去网络化：无云端同步、无 WebDAV、无自动更新，也不存在浏览器分支。
import { invoke } from '@tauri-apps/api/core'

// 纯桌面应用：始终运行在 Tauri 环境（保留该判断以兼容既有分支代码）。
export const isTauriEnvironment = () => true

export type AttachmentKind = 'image' | 'pdf'
export type AnnotationTool = 'pen' | 'rectangle' | 'arrow' | 'text'

export interface AttachmentAnnotation {
  id: string
  page: number
  tool: AnnotationTool
  color: string
  strokeWidth: number
  x: number
  y: number
  endX?: number
  endY?: number
  text?: string
  points?: Array<{ x: number; y: number }>
}

export interface ScrewAttachment {
  id: string
  screwSpecId: string
  displayName: string
  fileName: string
  mimeType: string
  size: number
  relativePath: string
  annotations: AttachmentAnnotation[]
  sortOrder: number
  createdAt: string
  updatedAt: string
}

export interface AttachmentContent {
  attachment: ScrewAttachment
  /** base64 内容（兼容保留）。桌面端优先使用 rawBytes（二进制 IPC 直读，避免大文件过 JSON/base64 卡顿）。 */
  data: string
  /** 桌面端：附件原始字节（tauri::ipc::Response 裸二进制直传）。 */
  rawBytes?: ArrayBuffer
}

// 清空可清除下拉框（t-select clearable）时，TDesign 把 v-model 置为 undefined；
// Tauri invoke 走 JSON 序列化会丢掉值为 undefined 的键 → 后端收不到该字段 → 旧值原样保留，
// 表现为「只能换不能清空」。这里统一把 undefined/null 规范成空字符串，确保清空能落库。
function normalizePayload(data: Record<string, any> | null | undefined): Record<string, any> {
  const out: Record<string, any> = {}
  for (const [k, v] of Object.entries(data ?? {})) {
    out[k] = v === undefined || v === null ? '' : v
  }
  return out
}

// 创建通用 CRUD API：Tauri invoke 本地 SQLite。
function createApi(sheetName: string) {
  return {
    getAll: () => invoke<any[]>('get_all_records', { sheetName }),
    getById: (id: string) => invoke<any>('get_record', { sheetName, id }),
    add: async (data: any) => {
      const created = await invoke<any>('add_record', { sheetName, item: normalizePayload(data) })
      const name = (created && (created.name || created.id)) || ''
      const recordId = (created && (created.id ?? '')) || ''
      // 写入操作日志（本地 SQLite）
      invoke('log_operation', {
        tableName: sheetName,
        operation: 'add',
        recordId,
        summary: `新增 ${sheetName}：${name}`,
      }).catch(() => {})
      return created
    },
    update: async (id: string, data: any) => {
      // 更新前先读取旧值，用于生成「字段: 旧→新」的变更摘要
      let before: any = null
      try {
        before = (await invoke<any>('get_record', { sheetName, id })) || {}
      } catch {
        before = null
      }
      const payload = normalizePayload(data)
      const updated = await invoke<any>('update_record', { sheetName, id, data: payload })
      const curName = (before && (before.name || id)) || id
      const changes = Object.entries(payload)
        .filter(([k, v]) => k !== 'id' && String((before && before[k]) ?? '') !== String(v ?? ''))
        .map(([k, v]) => `${k}: ${String((before && before[k]) ?? '') || '空'}→${String(v ?? '') || '空'}`)
      invoke('log_operation', {
        tableName: sheetName,
        operation: 'update',
        recordId: id,
        summary: `修改 ${sheetName}：${curName}${changes.length ? `（${changes.join('；')}）` : ''}`,
      }).catch(() => {})
      return updated
    },
    remove: async (id: string) => {
      let name = id
      try {
        const rec = await invoke<any>('get_record', { sheetName, id })
        name = (rec && (rec.name || id)) || id
      } catch {
        /* 保留 id */
      }
      const deleted = await invoke<boolean>('delete_record', { sheetName, id })
      invoke('log_operation', {
        tableName: sheetName,
        operation: 'delete',
        recordId: id,
        summary: `删除 ${sheetName}：${name}`,
      }).catch(() => {})
      return deleted
    },
  }
}

// 表名常量
export const SHEETS = {
  SCREW_SPEC: '螺丝规格表',
  SCREW_CUSTOMER_CODE: '螺丝客户编号表',
  PUNCH_INFO: '冲头信息表',
  PUNCH_ORDER: '冲头入库记录',
  PUNCH_USE: '冲头领用记录',
  PUNCH_LINK: '冲头-螺丝规格关联',
  PUNCH_STOCK: '冲头库存汇总',
  DIE_INFO: '牙板信息表',
  DIE_ORDER: '牙板入库记录',
  DIE_USE: '牙板领用记录',
  DIE_LINK: '牙板-螺丝规格关联',
  DIE_STOCK: '牙板库存汇总',
  BELT_INFO: '皮带信息表',
  BELT_ORDER: '皮带入库记录',
  BELT_USE: '皮带使用记录',
  BELT_STOCK: '皮带库存汇总',
  MAIN_MOLD_INFO: '主模具信息表',
  MAIN_MOLD_ORDER: '主模具入库记录',
  MAIN_MOLD_USE: '主模具使用记录',
  MAIN_MOLD_LINK: '主模具-线材关联',
  MAIN_MOLD_STOCK: '主模具库存汇总',
  SCISSOR_INFO: '剪刀信息表',
  SCISSOR_ORDER: '剪刀入库记录',
  SCISSOR_USE: '剪刀使用记录',
  SCISSOR_LINK: '剪刀-线材关联',
  SCISSOR_STOCK: '剪刀库存汇总',
  UPPER_PUNCH_INFO: '上冲信息表',
  UPPER_PUNCH_ORDER: '上冲入库记录',
  UPPER_PUNCH_USE: '上冲使用记录',
  UPPER_PUNCH_LINK: '上冲-线材关联',
  UPPER_PUNCH_STOCK: '上冲库存汇总'
}

// 各模块 API
export const screwSpecApi = createApi(SHEETS.SCREW_SPEC)
export const screwCustomerCodeApi = createApi(SHEETS.SCREW_CUSTOMER_CODE)

export const screwAttachmentApi = {
  list: (screwSpecId: string) => invoke<ScrewAttachment[]>('list_screw_attachments', { screwSpecId }),
  counts: () => invoke<Record<string, number>>('get_screw_attachment_counts'),
  import: (screwSpecId: string, sourcePath: string) => invoke<ScrewAttachment>('import_screw_attachment', { screwSpecId, sourcePath }),
  importFile: async (_screwSpecId: string, _file: File): Promise<ScrewAttachment> => {
    throw new Error('桌面应用请通过系统文件选择器导入附件')
  },
  read: async (attachmentId: string): Promise<AttachmentContent> => {
    // 元数据（轻量 JSON）与正文（裸二进制 IPC）分开取：正文不经 JSON/base64 序列化，
    // 大图/PDF 不再产生巨型字符串卡死 WebView
    const meta = await invoke<{ attachment: ScrewAttachment }>('get_screw_attachment_path', {
      attachmentId,
    })
    const rawBytes = await invoke<ArrayBuffer>('read_screw_attachment_raw', { attachmentId })
    return { attachment: meta.attachment, data: '', rawBytes }
  },
  update: (attachmentId: string, data: { displayName?: string; annotations?: AttachmentAnnotation[]; sortOrder?: number }) =>
    invoke<ScrewAttachment>('update_screw_attachment', { attachmentId, ...data }),
  remove: (attachmentId: string) => invoke<boolean>('delete_screw_attachment', { attachmentId }),
}

/** 螺丝样品图（独立于附件）：一规格一张，dataUrl 存 SQLite。 */
export const screwSampleImageApi = {
  get: (screwSpecId: string) => invoke<any>('get_screw_sample_image', { screwSpecId }),
  list: () => invoke<any[]>('list_screw_sample_images'),
  set: (screwSpecId: string, sourcePath: string) =>
    invoke<any>('set_screw_sample_image', { screwSpecId, sourcePath }),
  remove: (screwSpecId: string) => invoke<boolean>('delete_screw_sample_image', { screwSpecId }),
}

export const punchApi = createApi(SHEETS.PUNCH_INFO)
export const punchOrderApi = createApi(SHEETS.PUNCH_ORDER)
export const punchUseApi = createApi(SHEETS.PUNCH_USE)
export const punchLinkApi = createApi(SHEETS.PUNCH_LINK)
export const punchStockApi = createApi(SHEETS.PUNCH_STOCK)

export const dieApi = createApi(SHEETS.DIE_INFO)
export const dieOrderApi = createApi(SHEETS.DIE_ORDER)
export const dieUseApi = createApi(SHEETS.DIE_USE)
export const dieLinkApi = createApi(SHEETS.DIE_LINK)
export const dieStockApi = createApi(SHEETS.DIE_STOCK)

export const beltApi = createApi(SHEETS.BELT_INFO)
export const beltOrderApi = createApi(SHEETS.BELT_ORDER)
export const beltUseApi = createApi(SHEETS.BELT_USE)
export const beltStockApi = createApi(SHEETS.BELT_STOCK)

export const mainMoldApi = createApi(SHEETS.MAIN_MOLD_INFO)
export const mainMoldOrderApi = createApi(SHEETS.MAIN_MOLD_ORDER)
export const mainMoldUseApi = createApi(SHEETS.MAIN_MOLD_USE)
export const mainMoldLinkApi = createApi(SHEETS.MAIN_MOLD_LINK)
export const mainMoldStockApi = createApi(SHEETS.MAIN_MOLD_STOCK)

export const scissorApi = createApi(SHEETS.SCISSOR_INFO)
export const scissorOrderApi = createApi(SHEETS.SCISSOR_ORDER)
export const scissorUseApi = createApi(SHEETS.SCISSOR_USE)
export const scissorLinkApi = createApi(SHEETS.SCISSOR_LINK)
export const scissorStockApi = createApi(SHEETS.SCISSOR_STOCK)

export const upperPunchApi = createApi(SHEETS.UPPER_PUNCH_INFO)
export const upperPunchOrderApi = createApi(SHEETS.UPPER_PUNCH_ORDER)
export const upperPunchUseApi = createApi(SHEETS.UPPER_PUNCH_USE)
export const upperPunchLinkApi = createApi(SHEETS.UPPER_PUNCH_LINK)
export const upperPunchStockApi = createApi(SHEETS.UPPER_PUNCH_STOCK)

// 库存计算 API（本地 SQLite + Rust 核心计算）
export const stockCalcApi = {
  calculateAll: () => invoke<Record<string, any[]>>('calculate_stock', { stockType: 'all' }),
  calculate: (type: string) => invoke<any[]>('calculate_stock', { stockType: type }),
}

// 数据导入导出 API（本地文件系统）
// 导出分组：螺丝规格 / 冲头 / 牙板 / 皮带 / 主模具 / 剪刀 / 上冲
export const EXPORT_GROUPS = [
  { id: '螺丝规格', label: '螺丝规格' },
  { id: '冲头', label: '冲头' },
  { id: '牙板', label: '牙板' },
  { id: '皮带', label: '皮带' },
  { id: '主模具', label: '主模具' },
  { id: '剪刀', label: '剪刀' },
  { id: '上冲', label: '上冲' }
] as const

export interface ExcelSheetInfo {
  name: string
  table: string
  matchedByHeader: boolean
  rowCount: number
  systemCalculated: boolean
}

export interface ExcelSheetSelection {
  name: string
  table: string
}

export const dataApi = {
  exportGroup: (groupId: string, destinationPath: string) =>
    invoke<{ success: boolean; filePath: string; group: string }>('export_excel_group', { groupId, destinationPath }),
  exportAllGroupsZip: (destinationPath: string) =>
    invoke<{ success: boolean; filePath: string }>('export_all_excel_zip', { destinationPath }),
  listExcelSheets: (sourcePath: string) =>
    invoke<ExcelSheetInfo[]>('list_excel_sheets', { sourcePath }),
  importExcelSheets: (sourcePath: string, selections: ExcelSheetSelection[]) =>
    invoke<{ success: boolean; stats: Record<string, number> }>('import_excel_sheets', { sourcePath, selections }),
  exportPackage: (destinationPath: string, configurationJson?: string) =>
    invoke<{ success: boolean; filePath: string }>('export_data_package', { destinationPath, configurationJson }),
  importPackage: (sourcePath: string) =>
    invoke<{ success: boolean; stats: Record<string, number>; attachmentCount: number; configuration?: string | null }>('import_data_package', { sourcePath }),
}

// 配置 API（数据文件路径）
export const settingsApi = {
  getDataPath: () => invoke<string>('get_file_path_cmd'),
  setDataPath: (path: string) => invoke<{ success: boolean; filePath: string }>('set_file_path', { path }),
}

// 备份 API（本地 ZIP 备份，Rust 文件系统实现）
export const backupApi = {
  backup: () => invoke<any>('backup_data'),
  getConfig: () => invoke<any>('get_backup_config'),
  setConfig: (backupCount: number, backupPath: string | null) => invoke<any>('set_backup_config', { backupCount, backupPath }),
  list: () => invoke<any[]>('list_backups'),
  toggleLock: (index: number | string) => invoke<{ success: boolean; locked: boolean }>('toggle_backup_lock', { index }),
  deleteBackup: async () => ({ success: false, message: '请在备份目录中管理备份文件' }),
  restore: (backupPath: string) => invoke<{ success: boolean }>('restore_backup', { backupPath }),
}

// 离线模式开关（本机偏好；纯本地版本下仅作为设置项保留）
export const offlineModeApi = {
  get: () => invoke<boolean>('get_offline_mode'),
  set: (offline: boolean) => invoke<{ success: boolean; offline: boolean }>('set_offline_mode', { offline }),
}

// 删除权限 API（本地 SQLite system 设置）
export const allowDeleteApi = {
  get: () => invoke<boolean>('get_allow_delete'),
  set: (allow: boolean) => invoke<any>('set_allow_delete', { allow }),
}

export const dieMachineTypeApi = {
  get: () => invoke<string[]>('get_die_machine_types'),
  set: (machineTypes: string[]) => invoke<{ success: boolean; machineTypes: string[] }>('set_die_machine_types', { machineTypes }),
}

export const punchSpecApi = {
  get: () => invoke<string[]>('get_punch_specs'),
  set: (specs: string[]) => invoke<{ success: boolean; specs: string[] }>('set_punch_specs', { specs }),
}

// 包装箱标识产品模板：存本机 SQLite meta 表（随数据文件/备份/完整数据包迁移）。
export const boxLabelPresetApi = {
  /** 读取模板 JSON 字符串；null 表示该数据文件从未存过（首次使用，需初始化内置模板） */
  get: () => invoke<string | null>('get_box_label_presets'),
  /** 整表写回模板 JSON 字符串 */
  save: (presetsJson: string) => invoke<{ success: boolean }>('set_box_label_presets', { presetsJson }),
}

// 标签录入数据（包装箱标识 / 包装标签）：存 SQLite meta 表，随数据文件 / 备份 / 完整数据包迁移
export const boxLabelFormApi = {
  get: () => invoke<string | null>('get_box_label_form'),
  save: (formJson: string) => invoke<{ success: boolean }>('set_box_label_form', { formJson }),
}
export const packLabelFormApi = {
  get: () => invoke<string | null>('get_pack_label_form'),
  save: (formJson: string) => invoke<{ success: boolean }>('set_pack_label_form', { formJson }),
}

// 全局公司信息（打印用公司名称 / 公司代码）：存 SQLite meta 表
export const companyInfoApi = {
  get: () => invoke<string | null>('get_company_info'),
  save: (infoJson: string) => invoke<{ success: boolean }>('set_company_info', { infoJson }),
}

// ========== 操作日志 ==========
export interface OperationLogEntry {
  id: number
  ts: number
  tableName: string
  operation: 'add' | 'update' | 'delete' | 'import'
  recordId: string
  summary: string
  /** 操作人：本机使用者 */
  user: string
  /** 平台来源：桌面 */
  platform: string
  /** 设备唯一标识（per-machine uuid） */
  device: string
}

export const operationLogApi = {
  get: (limit = 500, offset = 0) =>
    invoke<{ total: number; items: OperationLogEntry[]; source?: 'local' }>('get_operation_logs', { limit, offset }),
  clear: () => invoke<boolean>('clear_operation_logs'),
}
