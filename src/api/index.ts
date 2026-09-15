import { invoke } from '@tauri-apps/api/core'
import { notifyDataSynced } from '../composables/useSyncRefresh'
// Web 版直连层（Supabase）：生产 Web 构建注入 env 后启用，浏览器直连云端真源。
// Tauri 桌面端永不经过此层（isTauri 分支优先）；开发 mock 预览在未配置 env 时保持。
import {
  webSupabaseConfigured,
  getSupabase as webGetSupabase,
  webGetSession as webGetSessionImpl,
  webLogin as webLoginImpl,
  webLogout as webLogoutImpl,
  webTestConnection as webTestConnectionImpl,
  webGetAll as webGetAllImpl,
  webGetById as webGetByIdImpl,
  webAdd as webAddImpl,
  webUpdate as webUpdateImpl,
  webDelete as webDeleteImpl,
  webNextIdForTable as webNextIdForTableImpl,
  webCalculateStock as webCalculateStockImpl,
  webCalculateAllStock as webCalculateAllStockImpl,
  exportGroupXlsx as exportGroupXlsxImpl,
  webGetSetting as webGetSettingImpl,
  webSetSetting as webSetSettingImpl,
  webLogOperation as webLogOperationImpl,
  webListAttachments as webListAttachmentsImpl,
  webUploadAttachment as webUploadAttachmentImpl,
  webDownloadAttachment as webDownloadAttachmentImpl,
  webDeleteAttachment as webDeleteAttachmentImpl,
  validateAttachmentFile,
  resolveFileMime,
  webUpdateAttachmentMeta as webUpdateAttachmentMetaImpl,
  webAgentStream as webAgentStreamImpl,
  webSyncFromSupabase as webSyncFromSupabaseImpl,
  webPushPending as webPushPendingImpl,
  webGetAgentConfigs as webGetAgentConfigsImpl,
  webGetCurrentAgentConfig as webGetCurrentAgentConfigImpl,
  webSaveAgentConfigs as webSaveAgentConfigsImpl,
  webSetCurrentAgentConfig as webSetCurrentAgentConfigImpl,
  webApplyAgentChanges as webApplyAgentChangesImpl,
  webGetAutoBackupConfig as webGetAutoBackupConfigImpl,
  webSetAutoBackupConfig as webSetAutoBackupConfigImpl,
  webCreateBackup as webCreateBackupImpl,
  webListBackups as webListBackupsImpl,
  webToggleBackupLock as webToggleBackupLockImpl,
  webDeleteBackup as webDeleteBackupImpl,
  webRestoreSnapshot as webRestoreSnapshotImpl,
} from './web'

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
  /** base64 内容（Web 端）。桌面端优先使用 rawBytes（二进制 IPC 直读，避免大文件过 JSON/base64 卡顿）。 */
  data: string
  /** 桌面端：附件原始字节（tauri::ipc::Response 裸二进制直传）。 */
  rawBytes?: ArrayBuffer
}

// ========== 浏览器预览模式 ==========
// 在纯浏览器环境（无 Tauri 后端）提供 mock 数据，便于开发/自测/演示。
// Tauri 桌面应用内走真实 invoke，不受影响。
export const isTauriEnvironment = () =>
  typeof window !== 'undefined' &&
  '__TAURI_INTERNALS__' in (window as any)

const isTauri = isTauriEnvironment

// 创建通用 CRUD API：Tauri 走 invoke；浏览器一律直连 Supabase 云端真源（生产 Web 版）。
// 未配置 SUPABASE env 时抛错提示（开发预览请在 .env 注入真实 URL + publishable key）。
// 不再内置前端 mock：要假数据应接入假后端链接（后端返回假数据），而非前端硬编码。
function createWebApi(sheetName: string) {
  return {
    getAll: () => webGetAllImpl(sheetName),
    getById: (id: string) => webGetByIdImpl(sheetName, id),
    add: async (data: any) => {
      // id 缺失时向云端申请全局唯一 id（跨端唯一）
      let payload = { ...data }
      if (!payload.id) {
        const newId = await webNextIdForTableImpl(sheetName)
        if (newId) payload = { ...payload, id: newId }
      }
      const created = await webAddImpl(sheetName, payload)
      const name = (created && (created.name || created.id)) || ''
      webLogOperationImpl({
        table_name: sheetName,
        operation: 'add',
        record_id: created?.id ?? '',
        summary: `新增 ${sheetName}：${name}`,
      }).catch(() => {})
      return created
    },
    update: async (id: string, data: any) => {
      let before: any = null
      try {
        before = (await webGetByIdImpl(sheetName, id)) || {}
      } catch {
        before = null
      }
      const updated = await webUpdateImpl(sheetName, id, data)
      const curName = (before && (before.name || id)) || id
      const changes = Object.entries(data)
        .filter(([k, v]) => k !== 'id' && String((before && before[k]) ?? '') !== String(v ?? ''))
        .map(([k, v]) => `${k}: ${String((before && before[k]) ?? '') || '空'}→${String(v ?? '') || '空'}`)
      webLogOperationImpl({
        table_name: sheetName,
        operation: 'update',
        record_id: id,
        summary: `修改 ${sheetName}：${curName}${changes.length ? `（${changes.join('；')}）` : ''}`,
      }).catch(() => {})
      return updated
    },
    remove: async (id: string) => {
      let name = id
      try {
        const rec = await webGetByIdImpl(sheetName, id)
        name = (rec && (rec.name || id)) || id
      } catch {
        /* 保留 id */
      }
      const deleted = await webDeleteImpl(sheetName, id)
      webLogOperationImpl({
        table_name: sheetName,
        operation: 'delete',
        record_id: id,
        summary: `删除 ${sheetName}：${name}`,
      }).catch(() => {})
      return deleted
    },
  }
}

/**
 * 写入口归一：TDesign 单选 Select 点「清除」后 v-model 会变成 undefined
 * （tdesign-vue-next select 的 onClear 执行 setInnerValue(void 0)），
 * 而 JSON 序列化会直接丢弃值为 undefined 的键 —— 后端只按「收到哪些列」更新，
 * 于是被清空的字段保存后仍是旧值（典型现象：清空客户名保存后客户还在）。
 * 统一把 undefined/null 归一为空串；Rust 侧本就把 Null 转空串，口径一致。
 */
function normalizeWriteData(data: any): any {
  if (!data || typeof data !== 'object' || Array.isArray(data)) return data
  const out: Record<string, any> = {}
  for (const [key, value] of Object.entries(data)) {
    out[key] = value === undefined || value === null ? '' : value
  }
  return out
}

export function createApi(sheetName: string) {
  if (!isTauri()) {
    return createWebApi(sheetName)
  }
  return {
    getAll: () => invoke<any[]>('get_all_records', { sheetName }),
    getById: (id: string) => invoke<any>('get_record', { sheetName, id }),
    add: async (data: any) => {
      const payload = normalizeWriteData(data)
      const created = await invoke<any>('add_record', { sheetName, item: payload })
      const name = (created && (created.name || created.id)) || ''
      const recordId = (created && (created.id ?? '')) || ''
      // 写入操作日志（Tauri 模式此前漏写，导致日志页为空）
      invoke('log_operation', {
        tableName: sheetName,
        operation: 'add',
        recordId,
        summary: `新增 ${sheetName}：${name}`,
      }).catch(() => {})
      return created
    },
    update: async (id: string, data: any) => {
      // 清空的字段必须以空串提交，否则 undefined 键被 JSON 序列化丢掉、该列不更新
      const payload = normalizeWriteData(data)
      // 更新前先读取旧值，用于生成「字段: 旧→新」的变更摘要
      let before: any = null
      try {
        before = (await invoke<any>('get_record', { sheetName, id })) || {}
      } catch {
        before = null
      }
      const updated = await invoke<any>('update_record', { sheetName, id, data: payload })
      const curName = (before && (before.name || id)) || id
      const changes = Object.entries(payload)
        .filter(([k, v]) => k !== 'id' && String((before && before[k]) ?? '') !== String(v ?? ''))
        .map(([k, v]) => `${k}: ${String((before && before[k]) ?? '') || '空'}→${String(v ?? '') || '空'}`)
      const summary = `修改 ${sheetName}：${curName}${changes.length ? `（${changes.join('；')}）` : ''}`
      invoke('log_operation', {
        tableName: sheetName,
        operation: 'update',
        recordId: id,
        summary,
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

// Web 附件辅助：获取 Supabase 客户端。
function getSupabaseClientForCounts() {
  return webGetSupabase()
}

function webMetaToScrewAttachment(meta: any): ScrewAttachment {
  return {
    id: meta.id ?? '',
    screwSpecId: meta.screwSpecId ?? '',
    displayName: meta.displayName ?? meta.fileName ?? '',
    fileName: meta.fileName ?? '',
    mimeType: meta.mimeType ?? 'application/octet-stream',
    size: Number(meta.size ?? 0),
    relativePath: meta.relativePath ?? '',
    annotations: Array.isArray(meta.annotations) ? (meta.annotations as AttachmentAnnotation[]) : [],
    sortOrder: Number(meta.sortOrder ?? 0),
    createdAt: meta.createdAt ?? '',
    updatedAt: meta.updatedAt ?? meta.createdAt ?? '',
  }
}

function blobToBase64(blob: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => {
      const result = String(reader.result || '')
      const idx = result.indexOf(',')
      resolve(idx >= 0 ? result.slice(idx + 1) : result)
    }
    reader.onerror = () => reject(new Error('读取附件失败'))
    reader.readAsDataURL(blob)
  })
}

export const screwAttachmentApi = isTauri()
  ? {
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
  : {
      // 浏览器：直连 Supabase Storage + attachments_meta（不再用前端 mock）。
      list: async (screwSpecId: string) => {
        const metas = await webListAttachmentsImpl(screwSpecId)
        return metas.map(webMetaToScrewAttachment)
      },
      counts: async () => {
        const { data, error } = await getSupabaseClientForCounts().from('attachments_meta').select('screwSpecId')
        if (error) throw new Error(`读取附件统计失败: ${error.message}`)
        const counts: Record<string, number> = {}
        for (const row of data ?? []) {
          const key = String(row['screwSpecId'] ?? '')
          counts[key] = (counts[key] ?? 0) + 1
        }
        return counts
      },
      import: async (_screwSpecId: string, _sourcePath: string): Promise<ScrewAttachment> => {
        throw new Error('浏览器模式不支持文件路径导入，请使用文件选择')
      },
      importFile: async (screwSpecId: string, file: File): Promise<ScrewAttachment> => {
        // 共享校验（mime 按扩展名兜底；图片自动压缩后按 20MB 终检）
        const err = validateAttachmentFile(file)
        if (err) throw new Error(err)
        const meta = await webUploadAttachmentImpl({ screwSpecId, bytes: file, fileName: file.name, mimeType: resolveFileMime(file) })
        return webMetaToScrewAttachment(meta)
      },
      read: async (attachmentId: string): Promise<AttachmentContent> => {
        // 读取二进制（需先拿到元数据获取 relativePath）
        const { data, error } = await getSupabaseClientForCounts().from('attachments_meta').select('*').eq('id', attachmentId).maybeSingle()
        if (error) throw new Error(`读取附件元数据失败: ${error.message}`)
        if (!data) throw new Error('附件不存在')
        const meta = webMetaToScrewAttachment(data as Record<string, unknown>)
        const blob = await webDownloadAttachmentImpl(meta as any)
        const b64 = await blobToBase64(blob)
        return { attachment: meta, data: b64 }
      },
      update: async (attachmentId: string, data: { displayName?: string; annotations?: AttachmentAnnotation[]; sortOrder?: number }) => {
        await webUpdateAttachmentMetaImpl(attachmentId, data as any)
        const { data: row, error: rowErr } = await getSupabaseClientForCounts().from('attachments_meta').select('*').eq('id', attachmentId).maybeSingle()
        if (rowErr) throw new Error(`读取附件元数据失败: ${rowErr.message}`)
        if (!row) throw new Error('附件不存在')
        return webMetaToScrewAttachment(row as Record<string, unknown>)
      },
      remove: async (attachmentId: string) => {
        const { data, error } = await getSupabaseClientForCounts().from('attachments_meta').select('*').eq('id', attachmentId).maybeSingle()
        if (error) throw new Error(`读取附件元数据失败: ${error.message}`)
        if (data) await webDeleteAttachmentImpl(webMetaToScrewAttachment(data as Record<string, unknown>) as any)
        return true
      },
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

// 库存计算 API（浏览器预览模式返回 mock）
export const stockCalcApi = isTauri()
  ? {
      calculateAll: () => invoke<Record<string, any[]>>('calculate_stock', { stockType: 'all' }),
      calculate: (type: string) => invoke<any[]>('calculate_stock', { stockType: type }),
    }
  : {
      // 浏览器：调用 Rust 核心计算库 WASM（失败自动回退 TS 实现），直连 Supabase 拉数据。
      calculateAll: () => webCalculateAllStockImpl(),
      calculate: (type: string) => webCalculateStockImpl(type),
    }

// 数据导入导出 API（浏览器预览模式返回 mock）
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

export const dataApi = isTauri()
  ? {
      exportGroup: (groupId: string, destinationPath: string) =>
        invoke<{ success: boolean; filePath: string; group: string }>('export_excel_group', { groupId, destinationPath }),
      listExcelSheets: (sourcePath: string) =>
        invoke<ExcelSheetInfo[]>('list_excel_sheets', { sourcePath }),
      importExcelSheets: (sourcePath: string, selections: ExcelSheetSelection[]) =>
        invoke<{ success: boolean; stats: Record<string, number> }>('import_excel_sheets', { sourcePath, selections }),
      exportPackage: (destinationPath: string) => invoke<{ success: boolean; filePath: string }>('export_data_package', { destinationPath }),
      importPackage: (sourcePath: string) => invoke<{ success: boolean; stats: Record<string, number>; attachmentCount: number }>('import_data_package', { sourcePath }),
    }
  : {
      // 浏览器：SheetJS 直连 Supabase 生成/解析 Excel；本地路径参数忽略，返回 Blob 或空操作。
      exportGroup: async (groupId: string) => {
        const blob = await exportGroupXlsxImpl(groupId)
        return { success: true, filePath: `web-${groupId}.xlsx`, group: groupId, blob }
      },
      listExcelSheets: async () => [] as ExcelSheetInfo[],
      importExcelSheets: async (_sourcePath: string, _selections: ExcelSheetSelection[]) => ({ success: true, stats: {} }),
      exportPackage: async (_destinationPath: string) => ({ success: false, filePath: '' }),
      importPackage: async (_sourcePath: string) => ({ success: false, stats: {}, attachmentCount: 0 }),
    }

export interface WebDavConfigView {
  url: string
  remotePath: string
  usernameMasked: string
  credentialsConfigured: boolean
  credentialStore: string
  usingDevelopmentConfig: boolean
  autoUploadOnStart: boolean
  autoUploadOnExit: boolean
  lastEtag: string | null
  lastUploadedAt: string | null
  lastDownloadedAt: string | null
}

export interface WebDavRemoteStatus {
  connected: boolean
  exists: boolean
  remotePath: string
  etag: string | null
  lastModified: string | null
  size: number | null
}

export interface WebDavConfigInput {
  url: string
  remotePath: string
  username?: string
  password?: string
  autoUploadOnStart: boolean
  autoUploadOnExit: boolean
}

export const webdavApi = isTauri()
  ? {
      getConfig: () => invoke<WebDavConfigView>('get_webdav_config'),
      setConfig: (input: WebDavConfigInput) => invoke<{ success: boolean }>('set_webdav_config', { ...input }),
      testConnection: () => invoke<WebDavRemoteStatus>('test_webdav_connection'),
      getStatus: () => invoke<WebDavRemoteStatus>('get_webdav_status'),
      upload: (forceOverwrite = false) => invoke<{ success: boolean; etag: string | null; uploadedAt: string; size: number; sha256: string }>('upload_webdav_now', { forceOverwrite }),
      download: () => invoke<{ success: boolean; etag: string | null; sha256: string; checksumVerified: boolean }>('download_webdav_now'),
    }
  : {
      getConfig: async (): Promise<WebDavConfigView> => ({
        url: 'https://dav.example.com/dav/', remotePath: 'mold-management.moldpkg',
        usernameMasked: 'd***@example.com', credentialsConfigured: true, credentialStore: '浏览器预览模式',
        usingDevelopmentConfig: true, autoUploadOnStart: false, autoUploadOnExit: false,
        lastEtag: null, lastUploadedAt: null, lastDownloadedAt: null,
      }),
      setConfig: async () => ({ success: true }),
      testConnection: async (): Promise<WebDavRemoteStatus> => ({
        connected: true, exists: false, remotePath: 'mold-management.moldpkg', etag: null,
        lastModified: null, size: null,
      }),
      getStatus: async (): Promise<WebDavRemoteStatus> => ({
        connected: true, exists: false, remotePath: 'mold-management.moldpkg', etag: null,
        lastModified: null, size: null,
      }),
      upload: async () => ({ success: true, etag: 'mock-etag', uploadedAt: new Date().toISOString(), size: 0, sha256: '' }),
      download: async () => ({ success: true, etag: 'mock-etag', sha256: '', checksumVerified: true }),
    }

// 类型定义：Supabase 双写同步
export interface SupabaseConfigView {
  url: string
  configured: boolean
}

export interface SupabaseTestResult {
  success: boolean
  screwCount?: number
}

export interface SupabasePullResult {
  success: boolean
  total: number
  tables: Record<string, number>
  /** 本次因「本地缺行」被强制全量补齐的表（云端有效行数 > 本地行数）。 */
  repaired?: string[]
  /** 本次清理掉的「云端已标记废弃」行数。 */
  buried?: number
  /** 未能自动消除的数据差异（只报告，不自动删除本地数据）。 */
  drift?: Array<{ sheet: string; kind: 'missing' | 'localOnly'; local?: number; cloud?: number; count?: number; sample?: string[] }>
}

export interface SupabaseOutboxStatus {
  success: boolean
  pending: number
}

export interface SupabaseOutboxRetryResult {
  success: boolean
  sent: number
  remain: number
}

export interface SupabaseLoginResult {
  success: boolean
  email: string
}

export interface SupabaseSessionView {
  logged_in: boolean
  email: string | null
}

// Supabase 双写同步 API（云端真源，本地为副本）
export const supabaseApi = isTauri()
  ? {
      getConfig: () => invoke<SupabaseConfigView>('get_supabase_config'),
      setConfig: (url: string, serviceKey: string) =>
        invoke<{ success: boolean }>('set_supabase_config', { url, serviceKey }),
      testConnection: () => invoke<SupabaseTestResult>('test_supabase_connection'),
      pull: async (): Promise<SupabasePullResult> => {
        const result = await invoke<SupabasePullResult>('pull_supabase_now')
        // 桌面端拉取成功后必须广播 `mold:data-synced`：列表页的自动重载（useSyncRefresh）
        // 只监听该浏览器事件——Web 端由 shared/api/sync.ts 在同步轮内广播，桌面端此前没有任何
        // 广播点，导致「提示已拉取 N 条到本地，列表仍停在同步前的几条」。
        notifyDataSynced(result?.total)
        return result
      },
      getOutboxStatus: () => invoke<SupabaseOutboxStatus>('get_sync_outbox_status'),
      retryOutbox: () => invoke<SupabaseOutboxRetryResult>('retry_sync_outbox'),
      login: (username: string, password: string) =>
        invoke<SupabaseLoginResult>('login_supabase', { username, password }),
      getSession: () => invoke<SupabaseSessionView>('get_supabase_session'),
      logout: () => invoke<{ success: boolean }>('logout_supabase'),
    }
  : {
      // 浏览器：直连 Supabase 真实登录/会话（不再 mock）。
      getConfig: async (): Promise<SupabaseConfigView> => ({
        url: 'https://supabase 直连', configured: webSupabaseConfigured(),
      }),
      setConfig: async () => ({ success: true }),
      testConnection: async (): Promise<SupabaseTestResult> => {
        try {
          const count = await webTestConnectionImpl()
          return { success: true, screwCount: count }
        } catch {
          return { success: false, screwCount: 0 }
        }
      },
      pull: async (): Promise<SupabasePullResult> => {
        // P1 修复：此前是硬编码成功的空操作，DataBackup 还会弹「已拉取 0 条」假成功提示
        const result = await webSyncFromSupabaseImpl({ force: false })
        return { success: true, total: result.total, tables: result.tableCounts }
      },
      getOutboxStatus: async (): Promise<SupabaseOutboxStatus> => {
        const { pendingCount: webGetPendingCount } = await import('./web/outbox')
        return { success: true, pending: webGetPendingCount() }
      },
      retryOutbox: async (): Promise<SupabaseOutboxRetryResult> => {
        const r = await webPushPendingImpl()
        return { success: true, sent: r.flushed, remain: r.remaining }
      },
      login: async (username: string, password: string): Promise<SupabaseLoginResult> => {
        const err = await webLoginImpl(username, password)
        if (err) throw new Error(err)
        const session = await webGetSessionImpl()
        return { success: true, email: session.email ?? `${username}@mold.local` }
      },
      getSession: async (): Promise<SupabaseSessionView> => webGetSessionImpl(),
      logout: async () => {
        await webLogoutImpl()
        return { success: true }
      },
    }

// 配置 API（浏览器直连 Web 数据层）
export const settingsApi = isTauri()
  ? {
      getDataPath: () => invoke<string>('get_file_path_cmd'),
      setDataPath: (path: string) => invoke<{ success: boolean; filePath: string }>('set_file_path', { path }),
    }
  : {
      getDataPath: async () => '（Web 版，数据存于云端 Supabase）',
      setDataPath: async () => ({ success: true, filePath: '' }),
    }

// 备份 API（Web 端：IndexedDB 快照实现自动备份与备份记录；桌面端走 Rust 文件系统 ZIP 备份）
function formatWebBackupTime(ms: number): string {
  const d = new Date(ms)
  const p = (n: number) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`
}

const WEB_BACKUP_REASON_LABEL: Record<string, string> = {
  manual: '手动备份',
  startup: '启动备份',
  scheduled: '定时备份',
  pre_restore: '恢复前备份',
}

export const backupApi = isTauri()
  ? {
      backup: () => invoke<any>('backup_data'),
      getConfig: () => invoke<any>('get_backup_config'),
      setConfig: (backupCount: number, backupPath: string | null) => invoke<any>('set_backup_config', { backupCount, backupPath }),
      list: () => invoke<any[]>('list_backups'),
      toggleLock: (index: number | string) => invoke<{ success: boolean; locked: boolean }>('toggle_backup_lock', { index }),
      deleteBackup: async () => ({ success: false, message: '桌面端请在备份目录中管理备份文件' }),
      restore: (backupPath: string) => invoke<{ success: boolean }>('restore_backup', { backupPath }),
    }
  : {
      backup: async () => {
        const r = await webCreateBackupImpl('manual')
        return { success: !!r.ok && !r.skipped, skipped: r.skipped === true, message: r.message ?? '' }
      },
      getConfig: async () => {
        const c = webGetAutoBackupConfigImpl()
        return {
          enabled: c.enabled,
          intervalHours: c.intervalHours,
          keepCount: c.keepCount,
          backupCount: c.keepCount,
          backupPath: null,
          defaultBackupDir: '',
          effectiveBackupDir: '',
        }
      },
      setConfig: async (patch: { enabled?: boolean; intervalHours?: number; keepCount?: number }) => {
        webSetAutoBackupConfigImpl(patch ?? {})
        return { success: true }
      },
      list: async () =>
        (await webListBackupsImpl()).map((b) => ({
          id: b.id,
          backup_time: formatWebBackupTime(b.createdAt),
          backup_reason: WEB_BACKUP_REASON_LABEL[b.reason] ?? b.reason,
          backup_md5: b.checksum,
          locked: b.locked,
          row_count: b.rowCount,
          table_count: b.tableCount,
        })),
      toggleLock: async (id: number | string) => ({
        success: true,
        locked: await webToggleBackupLockImpl(String(id)),
      }),
      deleteBackup: async (id: number | string) => {
        await webDeleteBackupImpl(String(id))
        return { success: true }
      },
      restore: async (id: number | string) => {
        const summary = await webRestoreSnapshotImpl(String(id))
        return { success: true, summary }
      },
    }

// 离线模式（完全离线使用）：桌面端持久化在应用配置（Rust 侧同步门控），
// 浏览器端存 localStorage（web 端同步触发点读取同一 key）。
export const OFFLINE_MODE_KEY = 'mold_offline_mode'

export function webOfflineModeEnabled(): boolean {
  try {
    return localStorage.getItem(OFFLINE_MODE_KEY) === 'true'
  } catch {
    return false
  }
}

export const offlineModeApi = isTauri()
  ? {
      get: () => invoke<boolean>('get_offline_mode'),
      set: (offline: boolean) => invoke<{ success: boolean; offline: boolean }>('set_offline_mode', { offline }),
    }
  : {
      get: async () => webOfflineModeEnabled(),
      set: async (offline: boolean) => {
        try {
          localStorage.setItem(OFFLINE_MODE_KEY, String(offline))
        } catch {
          // 存储不可用时忽略（本次会话仍生效，由调用方自行持有状态）
        }
        return { success: true, offline }
      },
    }

// 删除权限 API（浏览器直连 system_settings 表）
export const allowDeleteApi = isTauri()
  ? {
      get: () => invoke<boolean>('get_allow_delete'),
      set: (allow: boolean) => invoke<any>('set_allow_delete', { allow }),
    }
  : {
      get: async () => (await webGetSettingImpl('allow_delete')) === 'true',
      set: async (allow: boolean) => {
        await webSetSettingImpl('allow_delete', String(allow))
        return { success: true }
      },
    }

export const dieMachineTypeApi = isTauri()
  ? {
      get: () => invoke<string[]>('get_die_machine_types'),
      set: (machineTypes: string[]) => invoke<{ success: boolean; machineTypes: string[] }>('set_die_machine_types', { machineTypes }),
    }
  : {
      get: async () => parseStringList(await webGetSettingImpl('die_machine_types')),
      set: async (machineTypes: string[]) => {
        await webSetSettingImpl('die_machine_types', JSON.stringify(machineTypes))
        return { success: true, machineTypes }
      },
    }

export const punchSpecApi = isTauri()
  ? {
      get: () => invoke<string[]>('get_punch_specs'),
      set: (specs: string[]) => invoke<{ success: boolean; specs: string[] }>('set_punch_specs', { specs }),
    }
  : {
      get: async () => parseStringList(await webGetSettingImpl('punch_specs')),
      set: async (specs: string[]) => {
        await webSetSettingImpl('punch_specs', JSON.stringify(specs))
        return { success: true, specs }
      },
    }

// 把 system_settings 里的 JSON 字符串列表解析为数组（失败返回空数组）。
function parseStringList(raw: string | null): string[] {
  if (!raw) return []
  try {
    const parsed = JSON.parse(raw)
    return Array.isArray(parsed) ? parsed.map((v) => String(v)) : []
  } catch {
    return []
  }
}

export type AgentProtocol = 'openai' | 'anthropic' | 'gemini'

export interface AgentProfileView {
  id: string
  name: string
  kind: 'builtin' | 'custom'
  provider: string
  format: string
  endpoint: string
  model: string
  apiKeyConfigured: boolean
  /** 该配置是否需要 API Key（false = 免费服务如 opencode Zen） */
  apiKeyRequired?: boolean
}

export interface AgentBuiltinView {
  value: string
  label: string
  model: string
  protocol: string
  /** 是否需要 API Key（false = 免费服务，无需填写 Key） */
  needsApiKey?: boolean
}

export interface ZenModelView {
  id: string
  label: string
  protocol: string
  free: boolean
}

export interface AgentConfigView {
  profiles: AgentProfileView[]
  active: string
  credentialStore: string
  builtins: AgentBuiltinView[]
  ccEndpoint?: string
  ccModels?: ZenModelView[]
  zenFreeModels?: ZenModelView[]
  zenModels?: ZenModelView[]
}

export interface AgentProfileInput {
  id: string
  name: string
  kind: 'builtin' | 'custom'
  provider: string
  format: string
  endpoint: string
  model: string
  apiKey?: string
  /** 该配置是否需要 API Key（false = 免费服务如 opencode Zen） */
  apiKeyRequired?: boolean
}

export interface AgentChange {
  operation: 'add' | 'update' | 'delete' | 'set_setting' | 'import' | 'add_knowledge' | 'remove_knowledge'
  table: string
  id?: string
  fields: Record<string, unknown>
  before?: Record<string, unknown> | null
  after?: Record<string, unknown> | null
  requireConfirm?: boolean
}

export interface AgentChatResult {
  answer: string
  changes: AgentChange[] | null
  reasoning?: string | null
}

export interface AgentExcelCompareTable {
  table: string
  matchKey: 'business' | 'id' | 'none'
  xlsxCount: number
  dbCount: number
  addedCount: number
  modifiedCount: number
  removedCount: number
  unchanged: number
  skipReason?: string
  added?: Record<string, string>[]
  modified?: { key: string; changes: Record<string, [string, string]> }[]
  removed?: string[]
}

export type AgentExcelCompareResult = AgentExcelCompareTable[]

/** AI 请求超时（毫秒）：防止 Tauri invoke 因后端网络挂起导致前端无限等待（用户看到"正在思考…"永不结束）。
 * 需大于 Rust 侧 reqwest 总超时（agent.rs 90s），让后端先报出具体错误，前端兜底只在后端完全失联时触发 */
const AGENT_REQUEST_TIMEOUT_MS = 95_000
function withAgentTimeout<T>(p: Promise<T>, label = 'AI 请求'): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => {
      reject(new Error(`${label}超时（${AGENT_REQUEST_TIMEOUT_MS / 1000}s），请检查网络或「API 配置」后重试`))
    }, AGENT_REQUEST_TIMEOUT_MS)
    p.then(v => { clearTimeout(timer); resolve(v) }, e => { clearTimeout(timer); reject(e) })
  })
}

// 把 AgentChange 转为 Web 层变更类型（仅支持 add/update/delete；其他操作类型忽略）。
function toWebChanges(changes: AgentChange[]): { action: 'add' | 'update' | 'delete'; table: string; data?: Record<string, unknown> }[] {
  const out: { action: 'add' | 'update' | 'delete'; table: string; data?: Record<string, unknown> }[] = []
  for (const c of changes) {
    if (c.operation !== 'add' && c.operation !== 'update' && c.operation !== 'delete') continue
    const data = (c.after ?? c.fields) as Record<string, unknown> | undefined
    if (c.operation === 'delete' && !data?.id) continue
    out.push({ action: c.operation, table: c.table, data })
  }
  return out
}

export const agentApi = isTauri()
  ? {
      getConfig: () => invoke<AgentConfigView>('get_agent_config'),
      setConfig: (input: { profiles: AgentProfileInput[]; active: string }) =>
        invoke<{ success: boolean }>('set_agent_config', { ...input }),
      chat: (question: string, history: { role: string; content: string }[], pageContext = '') =>
        withAgentTimeout(
          invoke<AgentChatResult>('agent_chat', { question, history, pageContext }),
          'AI 对话',
        ),
      applyChange: (change: AgentChange) =>
        invoke<{ success: boolean; operation: string; table: string; result: unknown }>('apply_agent_change', { change }),
      applyChanges: (changes: AgentChange[]) =>
        invoke<{ success: boolean; applied: { success: boolean; operation: string; table: string; result: unknown }[]; failed: { change: AgentChange; error: string }[] }>('apply_agent_changes', { changes }),
      compareExcel: (xlsxPath: string) =>
        invoke<AgentExcelCompareResult>('compare_excel', { xlsxPath }),
      analyzeExcel: (xlsxPath: string, history: { role: string; content: string }[], pageContext = '') =>
        withAgentTimeout(
          invoke<AgentChatResult>('agent_analyze_excel', { xlsxPath, history, pageContext }),
          'Excel 分析',
        ),
      getKnowledge: () => invoke<{ items: string[] }>('get_agent_knowledge'),
      addKnowledge: (entry: string) => invoke<{ success: boolean; count: number }>('add_agent_knowledge', { entry }),
      removeKnowledge: (index: number) => invoke<{ success: boolean; removed: string }>('remove_agent_knowledge', { index }),
      removeKnowledgeByEntry: (entry: string) => invoke<{ success: boolean; removed: string; count: number }>('remove_agent_knowledge_entry', { entry }),
      getConversation: (sessionId: string) =>
        invoke<{ messages: { role: string; content: string; reasoning?: string | null; createdAt?: string }[] }>('get_agent_conversation', { sessionId }),
      appendConversation: (sessionId: string, msg: { role: string; content: string; reasoning?: string | null }) =>
        invoke<{ success: boolean; id: string }>('append_agent_conversation', { sessionId, role: msg.role, content: msg.content, reasoning: msg.reasoning ?? null }),
      clearConversation: (sessionId: string) => invoke<{ success: boolean }>('clear_agent_conversation', { sessionId }),
    }
  : {
      // 浏览器：直连 Supabase + SSE LLM（不再 mock）。配置存 localStorage。
      getConfig: async (): Promise<AgentConfigView> => {
        const configs = webGetAgentConfigsImpl()
        const current = webGetCurrentAgentConfigImpl()
        return {
          profiles: configs.map((c) => ({
            id: c.id,
            name: c.name,
            kind: 'custom',
            provider: c.provider ?? '',
            format: 'openai',
            endpoint: c.endpoint,
            model: c.model,
            apiKeyConfigured: !!c.apiKey,
            apiKeyRequired: c.needsApiKey,
          })),
          active: current?.id ?? '',
          credentialStore: 'Web 浏览器（localStorage）',
          builtins: [],
          ccModels: [],
          zenFreeModels: [],
          zenModels: [],
        }
      },
      setConfig: async (input: { profiles: AgentProfileInput[]; active: string }) => {
        const configs = input.profiles.map((p) => ({
          id: p.id,
          name: p.name,
          endpoint: p.endpoint,
          model: p.model,
          apiKey: p.apiKey ?? '',
          needsApiKey: p.apiKeyRequired ?? true,
          provider: p.provider,
        }))
        webSaveAgentConfigsImpl(configs)
        if (input.active) webSetCurrentAgentConfigImpl(input.active)
        return { success: true }
      },
      chat: async (
        question: string,
        history: { role: string; content: string }[],
        pageContext = '',
      ): Promise<AgentChatResult> => {
        const config = webGetCurrentAgentConfigImpl()
        if (!config) throw new Error('未配置 AI 接口，请在「API 配置」中创建配置')
        const messages = history.map((m) => ({ role: m.role as 'user' | 'assistant', content: m.content }))
        messages.push({ role: 'user', content: question })
        const answer = await withAgentTimeout(
          webAgentStreamImpl(config, messages, () => {}, undefined, pageContext),
          'AI 对话',
        )
        return { answer, changes: null }
      },
      applyChange: async (change: AgentChange) => {
        const n = await webApplyAgentChangesImpl(toWebChanges([change]))
        return { success: n > 0, operation: change.operation, table: change.table, result: {} }
      },
      applyChanges: async (changes: AgentChange[]) => {
        const applied: { success: boolean; operation: string; table: string; result: unknown }[] = []
        for (const c of changes) {
          try {
            const n = await webApplyAgentChangesImpl(toWebChanges([c]))
            applied.push({ success: n > 0, operation: c.operation, table: c.table, result: {} })
          } catch {
            applied.push({ success: false, operation: c.operation, table: c.table, result: {} })
          }
        }
        return { success: true, applied, failed: [] }
      },
      compareExcel: async () => [],
      analyzeExcel: async (): Promise<AgentChatResult> => ({ answer: 'Web 版暂不支持 Excel 文件分析', changes: null }),
      getKnowledge: async () => ({ items: [] }),
      addKnowledge: async () => ({ success: true, count: 0 }),
      removeKnowledge: async () => ({ success: true, removed: '' }),
      removeKnowledgeByEntry: async () => ({ success: true, removed: '', count: 0 }),
      getConversation: async () => ({ messages: [] }),
      appendConversation: async () => ({ success: true, id: '' }),
      clearConversation: async () => ({ success: true }),
    }

// ========== 操作日志 ==========
export interface OperationLogEntry {
  id: number
  ts: number
  tableName: string
  operation: 'add' | 'update' | 'delete' | 'import'
  recordId: string
  summary: string
  /** 操作人：已登录端为账号名，无登录端为"匿名用户" */
  user: string
  /** 平台来源：桌面 / 浏览器 / Web(PWA) / Android / iOS */
  platform: string
  /** 设备唯一标识（per-machine uuid，用于区分同平台不同设备） */
  device: string
}

export const operationLogApi = isTauri()
  ? {
      get: (limit = 500, offset = 0) =>
        invoke<{ total: number; items: OperationLogEntry[]; source?: 'cloud' | 'local' | 'merged' }>('get_operation_logs', { limit, offset }),
      clear: () => invoke<boolean>('clear_operation_logs'),
    }
  : {
      // 浏览器：直连 operation_log 表（云端真源）。
      get: async (limit = 500, offset = 0) => {
        const client = webGetSupabase()
        const [{ data }, { count }] = await Promise.all([
          client
            .from('operation_log')
            .select('*')
            .order('ts', { ascending: false })
            .range(offset, offset + limit - 1),
          client.from('operation_log').select('*', { count: 'exact', head: true }),
        ])
        const items: OperationLogEntry[] = (data ?? []).map((row) => ({
          id: Number(row['id'] ?? 0),
          ts: Number(row['ts'] ?? 0),
          tableName: String(row['tableName'] ?? row['table_name'] ?? ''),
          operation: (String(row['operation'] ?? '') as OperationLogEntry['operation']),
          recordId: String(row['recordId'] ?? row['record_id'] ?? ''),
          summary: String(row['summary'] ?? ''),
          user: String(row['user'] ?? '匿名用户'),
          platform: String(row['platform'] ?? 'Web'),
          device: String(row['device'] ?? ''),
        }))
        return { total: count ?? items.length, items, source: 'cloud' as const }
      },
      clear: async () => {
        const client = webGetSupabase()
        const { error } = await client.from('operation_log').delete().neq('id', 0)
        return !error
      },
    }
