// Web 版附件服务：螺丝规格图纸/文件的云端上传与元数据管理。
// 对齐 PC 端约定：bucket=mold-attachments，对象路径={screwSpecId}/{attachmentId}，元数据存 attachments_meta。
import { getSupabase } from './supabaseClient'

export const WEB_ATTACHMENT_BUCKET = 'mold-attachments'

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

  // 2. 写元数据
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
  }
  const { error: metaErr } = await client.from('attachments_meta').upsert(meta)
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

/** 获取附件二进制（公开 URL + fetch）。 */
export async function webDownloadAttachment(meta: WebAttachmentMeta): Promise<Blob> {
  const client = getSupabase()
  const { data } = await client.storage
    .from(WEB_ATTACHMENT_BUCKET)
    .createSignedUrl(meta.relativePath, 3600)
  if (!data?.signedUrl) throw new Error('无法获取附件下载地址')
  const resp = await fetch(data.signedUrl)
  if (!resp.ok) throw new Error(`附件下载失败 ${resp.status}`)
  return resp.blob()
}

/** 获取附件公开 URL（供 <img> 直接展示）。 */
export async function webAttachmentPublicUrl(meta: WebAttachmentMeta): Promise<string> {
  const client = getSupabase()
  const { data } = await client.storage
    .from(WEB_ATTACHMENT_BUCKET)
    .createSignedUrl(meta.relativePath, 3600)
  return data?.signedUrl ?? ''
}

/** 删除附件（Storage 对象 + 元数据）。 */
export async function webDeleteAttachment(meta: WebAttachmentMeta): Promise<void> {
  const client = getSupabase()
  await client.storage.from(WEB_ATTACHMENT_BUCKET).remove([meta.relativePath])
  await client.from('attachments_meta').delete().eq('id', meta.id)
}

/**
 * 级联删除某螺丝规格的全部附件（元数据 + Storage 对象）。
 * 对齐桌面端 records.rs delete_for_screw：删除规格时同步清理其附件，不留孤儿。
 */
export async function webCascadeDeleteScrewAttachments(screwSpecId: string): Promise<void> {
  const client = getSupabase()
  const metas = await webListAttachments(screwSpecId)
  if (metas.length === 0) return
  // 先删 Storage 对象（尽力而为：失败仅告警，避免残留对象阻断元数据清理）
  const paths = metas.map((m) => m.relativePath).filter((p) => p.length > 0)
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
  await getSupabase().from('attachments_meta').update(patch).eq('id', id)
}
