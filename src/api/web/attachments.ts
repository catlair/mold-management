// Web 版附件服务：螺丝规格图纸/文件的云端上传与元数据管理。
// 对齐 PC 端约定：bucket=mold-attachments（私有桶），对象路径={screwSpecId}/{attachmentId}，元数据存 attachments_meta。
// 读取统一经 CF Worker 代理（cy.thefish.icu/att/*，校验登录态 + 边缘缓存加速），
// 本地开发（无代理）回退 1h 签名 URL。
import { getSupabase } from './supabaseClient'

export const WEB_ATTACHMENT_BUCKET = 'mold-attachments'
// 附件代理基地址（Worker 部署在 cy.thefish.icu；本地开发走签名 URL 回退）
export const WEB_ATTACHMENT_PROXY_BASE = 'https://cy.thefish.icu'

export interface WebAttachmentMeta {
  id: string
  screwSpecId: string
  displayName: string
  fileName: string
  mimeType: string
  size: number
  relativePath: string
  annotations: unknown[]
  sortOrder: number
  createdAt: string
  thumbPath: string
  /** 图片编辑产生的派生图：指向原图附件 id（原图永不覆盖） */
  derivedFrom: string
}

/** 上传大小/类型限制（与桌面端 attachments.rs 白名单对齐） */
export const ATTACHMENT_MAX_BYTES = 50 * 1024 * 1024
export const ATTACHMENT_ALLOWED_MIME = /^(image\/(png|jpeg|webp|gif)|application\/pdf)$/

export function validateAttachmentFile(file: File): string | null {
  if (!ATTACHMENT_ALLOWED_MIME.test(file.type)) return '仅支持 PNG、JPG、WEBP、GIF 和 PDF 文件'
  if (file.size > ATTACHMENT_MAX_BYTES) return '单个附件不能超过 50MB'
  return null
}

async function accessToken(): Promise<string> {
  try {
    const { data } = await getSupabase().auth.getSession()
    return data.session?.access_token ?? ''
  } catch {
    return ''
  }
}

function newAttachmentId(): string {
  return `att-${Date.now()}-${Math.random().toString(16).slice(2, 8)}`
}

function storagePath(screwSpecId: string, attachmentId: string): string {
  return `${screwSpecId}/${attachmentId}`
}

/** 上传附件（二进制 + 元数据）。返回生成的元数据。 */
export async function webUploadAttachment(input: {
  screwSpecId: string
  bytes: Blob
  fileName: string
  mimeType?: string
  displayName?: string
  /** 派生图来源附件 id（图片编辑保存为新版本时指向原图） */
  derivedFrom?: string
}): Promise<WebAttachmentMeta> {
  const { screwSpecId, bytes, fileName } = input
  const client = getSupabase()
  const id = newAttachmentId()
  const mime = input.mimeType ?? guessMime(fileName)
  const basePath = storagePath(screwSpecId, id)

  // 1. 上传二进制到 Storage
  const { error: uploadErr } = await client.storage
    .from(WEB_ATTACHMENT_BUCKET)
    .upload(basePath, bytes, { contentType: mime, upsert: true })
  if (uploadErr) throw uploadErr

  const meta: WebAttachmentMeta = {
    id,
    screwSpecId,
    displayName: input.displayName ?? fileName,
    fileName,
    mimeType: mime,
    size: bytes.size,
    relativePath: basePath,
    annotations: [],
    sortOrder: 0,
    createdAt: new Date().toISOString(),
    thumbPath: '',
    derivedFrom: input.derivedFrom ?? '',
  }
  // 2. 写元数据。注意：attachments_meta 仅 thumb_path / derived_from 为 snake_case（迁移遗留），
  //    其余列均为驼峰——直接把 camelCase 的 thumbPath 发上去会 PGRST204 找不到列，导致上传必败。
  const { thumbPath, derivedFrom, ...metaRow } = meta
  const { error: metaErr } = await client
    .from('attachments_meta')
    .upsert({ ...metaRow, thumb_path: thumbPath, derived_from: derivedFrom })
  if (metaErr) throw metaErr
  return meta
}

/** 列出某螺丝规格的附件元数据（按创建时间升序）。 */
export async function webListAttachments(screwSpecId: string): Promise<WebAttachmentMeta[]> {
  const { data, error } = await getSupabase()
    .from('attachments_meta')
    .select('*')
    .eq('screwSpecId', screwSpecId)
    .order('createdAt', { ascending: true })
  if (error) throw error
  return (data ?? []).map(normalizeMeta)
}

function normalizeMeta(row: Record<string, unknown>): WebAttachmentMeta {
  return {
    id: String(row['id'] ?? ''),
    screwSpecId: String(row['screwSpecId'] ?? ''),
    displayName: String(row['displayName'] ?? ''),
    fileName: String(row['fileName'] ?? ''),
    mimeType: String(row['mimeType'] ?? ''),
    size: toInt(row['size']),
    relativePath: String(row['relativePath'] ?? ''),
    annotations: Array.isArray(row['annotations']) ? (row['annotations'] as unknown[]) : [],
    sortOrder: toInt(row['sortOrder']),
    createdAt: String(row['createdAt'] ?? ''),
    thumbPath: String(row['thumb_path'] ?? ''),
    derivedFrom: String(row['derived_from'] ?? ''),
  }
}

function toInt(v: unknown): number {
  if (typeof v === 'number') return v
  const n = Number.parseInt(String(v ?? ''), 10)
  return Number.isFinite(n) ? n : 0
}

function guessMime(fileName: string): string {
  const lower = fileName.toLowerCase()
  if (lower.endsWith('.pdf')) return 'application/pdf'
  if (lower.endsWith('.png')) return 'image/png'
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg'
  if (lower.endsWith('.gif')) return 'image/gif'
  if (lower.endsWith('.webp')) return 'image/webp'
  if (lower.endsWith('.txt')) return 'text/plain'
  if (lower.endsWith('.xlsx')) return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
  if (lower.endsWith('.xls')) return 'application/vnd.ms-excel'
  return 'application/octet-stream'
}

/** 获取附件二进制：走 CF Worker 代理（私有桶 + 边缘缓存），本地开发回退签名 URL。 */
export async function webDownloadAttachment(meta: WebAttachmentMeta): Promise<Blob> {
  if (import.meta.env.DEV) {
    const client = getSupabase()
    const { data, error } = await client.storage
      .from(WEB_ATTACHMENT_BUCKET)
      .createSignedUrl(meta.relativePath, 3600)
    if (error || !data?.signedUrl) throw new Error(error?.message || '无法获取附件下载地址')
    const resp = await fetch(data.signedUrl)
    if (!resp.ok) throw new Error(`附件下载失败 ${resp.status}`)
    return resp.blob()
  }
  const token = await accessToken()
  const resp = await fetch(
    `${WEB_ATTACHMENT_PROXY_BASE}/att/${meta.relativePath}`,
    token ? { headers: { Authorization: `Bearer ${token}` } } : undefined,
  )
  if (!resp.ok) throw new Error(`附件下载失败 ${resp.status}`)
  return resp.blob()
}

/**
 * 获取附件展示用 object URL（fetch 代理 → blob → URL.createObjectURL）。
 * <img>/iframe 无法带 Authorization 头，因此统一先取 blob 再转 object URL。
 * 调用方负责在不用时 URL.revokeObjectURL()。
 */
export async function webAttachmentObjectUrl(meta: WebAttachmentMeta): Promise<string> {
  const blob = await webDownloadAttachment(meta)
  return URL.createObjectURL(blob)
}

/** 上传 PDF 首页缩略图对象（thumbPath 相对路径），供列表直接展示。 */
export async function webThumbObjectUrl(meta: WebAttachmentMeta): Promise<string> {
  if (!meta.thumbPath) return ''
  return webAttachmentObjectUrl({ ...meta, relativePath: meta.thumbPath })
}

/** 删除附件（Storage 对象 + 缩略图 + 元数据）。 */
export async function webDeleteAttachment(meta: WebAttachmentMeta): Promise<void> {
  const client = getSupabase()
  const paths = [meta.relativePath, meta.thumbPath].filter((p) => p.length > 0)
  const { error: rmErr } = await client.storage.from(WEB_ATTACHMENT_BUCKET).remove(paths)
  if (rmErr) console.warn(`[attachments] 删除 Storage 对象失败 ${meta.relativePath}`, rmErr)
  const { error: delErr } = await client.from('attachments_meta').delete().eq('id', meta.id)
  if (delErr) throw delErr
}

/**
 * 级联删除某螺丝规格的全部附件（元数据 + Storage 对象 + 缩略图）。
 * 对齐桌面端 records.rs delete_for_screw：删除规格时同步清理其附件，不留孤儿。
 */
export async function webCascadeDeleteScrewAttachments(screwSpecId: string): Promise<void> {
  const client = getSupabase()
  const metas = await webListAttachments(screwSpecId)
  if (metas.length === 0) return
  // 先删 Storage 对象（尽力而为：失败仅告警，避免残留对象阻断元数据清理）
  const paths = metas.flatMap((m) => [m.relativePath, m.thumbPath]).filter((p) => p.length > 0)
  if (paths.length > 0) {
    const { error } = await client.storage.from(WEB_ATTACHMENT_BUCKET).remove(paths)
    if (error) console.warn(`[attachments] 清理 Storage 对象失败 ${screwSpecId}`, error)
  }
  const { error: delErr } = await client
    .from('attachments_meta')
    .delete()
    .eq('screwSpecId', screwSpecId)
  if (delErr) throw delErr
}

/** 更新附件元数据（如标注、排序、显示名）。 */
export async function webUpdateAttachmentMeta(id: string, patch: Partial<WebAttachmentMeta>): Promise<void> {
  const { error } = await getSupabase().from('attachments_meta').update(patch).eq('id', id)
  if (error) throw error
}
