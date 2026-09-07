// Web 版附件服务：螺丝规格图纸/图片/文件的云端上传与元数据管理。
// 对齐 PC 端约定：bucket=mold-attachments（私有桶），元数据存 attachments_meta。
// 读取统一经 CF Worker 代理（cy.thefish.icu/att/*，校验登录态 + 边缘缓存加速），
// 本地开发（无代理）回退 1h 签名 URL。
//
// 内容寻址存储（2026-09-06）：
//   所有上传的二进制先算 SHA-256，对象键 = sha256/<hex>。同一张图无论传到哪个规格、
//   上传多少次，Storage 里只有一份（天然去重）；对象键即内容指纹，缓存永不失效。
//   元数据行记 sha256 与 relativePath；删除时按引用计数：仍有其他元数据行指向同一
//   对象键则只删元数据，不动二进制（避免误删共享内容）。
//   旧格式对象键 {screwSpecId}/{attachmentId} 的存量数据照常读取（relativePath 兼容），
//   删除时同样走引用计数（老路径天然唯一，引用计数恒为独占）。
//
// 本地图片缓存：附件展示统一经 Cache Storage（mold-att-v1）持久缓存，键为 /att/<对象键>。
// 对象键内容寻址/不可变，缓存永不过期；删除附件时同步清掉对应缓存条目。
import { getSupabase, minimalRest } from './supabaseClient'
import { attRecDelete, attRecGet, attRecGetAll, attRecPutMany } from './cache'

export const WEB_ATTACHMENT_BUCKET = 'mold-attachments'
// 附件代理基地址（Worker 部署在 cy.thefish.icu；本地开发走签名 URL 回退）
export const WEB_ATTACHMENT_PROXY_BASE = 'https://cy.thefish.icu'
// 本地图片缓存（Cache Storage）：键 = 代理 URL（对象键不可变 → 缓存条目永不过期）
const ATT_CACHE_NAME = 'mold-att-v1'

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
  /** 内容哈希（SHA-256 hex，小写）。旧数据可能为空串。 */
  sha256: string
  /** 服务器维护的 updated_at（增量/时间门哨兵）。本地构造的 meta 为当前时间，不落库（触发器自维护）。 */
  updatedAt: string
}

/** 上传大小限制 20MB（图片会先自动压缩再校验；PDF 硬限） */
export const ATTACHMENT_MAX_BYTES = 20 * 1024 * 1024
export const ATTACHMENT_ALLOWED_MIME = /^(image\/(png|jpeg|webp|gif)|application\/pdf)$/

/** 解析上传文件的 MIME：部分手机浏览器/WebView 返回空 type，按扩展名兜底。 */
export function resolveFileMime(file: File): string {
  return file.type || guessMime(file.name)
}

export function validateAttachmentFile(file: File): string | null {
  const mime = resolveFileMime(file)
  if (!ATTACHMENT_ALLOWED_MIME.test(mime)) return '仅支持 PNG、JPG、WEBP、GIF 和 PDF 文件'
  // 图片超限不拒：上传前会自动压缩，压缩后仍超限才报错（见 webUploadAttachment）
  if (!mime.startsWith('image/') && file.size > ATTACHMENT_MAX_BYTES) {
    return 'PDF 不能超过 20MB，请压缩后再上传'
  }
  return null
}

// ---- 图片自动压缩 ----
// 调研结论：浏览器端对图片压缩用 canvas 重采样（零依赖、手机可行）——长边压到 2560px、
// JPEG 质量 0.85 起步、仍超 4MB 则逐级降到 0.6；GIF 跳过（重编码会丢动画）。
// PDF 不做客户端压缩：pdf-lib 只重组不重编码（几乎不减小体积），pdfjs 渲染成图会丢文字层
// 且体积反增——业界普遍走服务端 Ghostscript 或要求用户压缩源文件，这里只做 20MB 硬限。
const IMAGE_COMPRESS_TRIGGER_BYTES = 1 * 1024 * 1024
const IMAGE_MAX_SIDE = 2560
const IMAGE_TARGET_BYTES = 4 * 1024 * 1024

async function compressImageBlob(blob: Blob): Promise<Blob | null> {
  try {
    const bitmap = await createImageBitmap(blob)
    const scale = Math.min(1, IMAGE_MAX_SIDE / Math.max(bitmap.width, bitmap.height))
    const canvas = document.createElement('canvas')
    canvas.width = Math.max(1, Math.round(bitmap.width * scale))
    canvas.height = Math.max(1, Math.round(bitmap.height * scale))
    const ctx = canvas.getContext('2d')!
    // JPEG 无透明通道，铺白底避免透明区域变黑
    ctx.fillStyle = '#ffffff'
    ctx.fillRect(0, 0, canvas.width, canvas.height)
    ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height)
    bitmap.close?.()
    let quality = 0.85
    while (quality >= 0.55) {
      const out = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/jpeg', quality))
      if (out && out.size <= IMAGE_TARGET_BYTES) return out
      quality -= 0.15
    }
    // 最低质量仍超目标也返回（后续 20MB 终检兜底）
    const last = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.55))
    return last
  } catch {
    // 解码失败（格式不支持等）返回 null，按原文件上传
    return null
  }
}

/** 内容哈希（SHA-256，hex 小写）。所有上传的二进制都经过 hash（内容寻址 + 去重 + 缓存键）。 */
export async function sha256Hex(blob: Blob): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', await blob.arrayBuffer())
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('')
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

// ---- 本地持久缓存（Cache Storage） ----

function attCacheUrl(relativePath: string): string {
  return `${WEB_ATTACHMENT_PROXY_BASE}/att/${relativePath}`
}

/** 从本地持久缓存取附件 blob；未命中返回 null。 */
async function attCacheMatch(relativePath: string): Promise<Blob | null> {
  try {
    if (typeof caches === 'undefined') return null
    const cache = await caches.open(ATT_CACHE_NAME)
    const hit = await cache.match(attCacheUrl(relativePath))
    return hit ? await hit.blob() : null
  } catch {
    return null
  }
}

/** 写入本地持久缓存（对象键不可变，写入即长期有效）。失败静默（缓存是优化不是依赖）。 */
async function attCachePut(relativePath: string, blob: Blob, mime: string): Promise<void> {
  try {
    if (typeof caches === 'undefined') return
    const cache = await caches.open(ATT_CACHE_NAME)
    await cache.put(attCacheUrl(relativePath), new Response(blob, { headers: { 'Content-Type': mime } }))
  } catch {
    // 配额满等场景静默：下次仍走网络
  }
}

/** 附件删除后清理本地缓存条目（含缩略图）。失败静默。 */
async function attCacheEvict(relativePaths: string[]): Promise<void> {
  try {
    if (typeof caches === 'undefined') return
    const cache = await caches.open(ATT_CACHE_NAME)
    for (const p of relativePaths) {
      if (p) await cache.delete(attCacheUrl(p))
    }
  } catch {
    // 静默
  }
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
  const { screwSpecId } = input
  const client = getSupabase()
  const id = newAttachmentId()

  // 图片自动压缩（GIF 除外）：超 1MB 触发，JPEG 重编码；压缩后按 20MB 终检
  let blob = input.bytes
  let mime = input.mimeType ?? (('name' in input.bytes ? resolveFileMime(input.bytes as File) : '') || guessMime(input.fileName))
  let fileName = input.fileName
  if (blob.size > IMAGE_COMPRESS_TRIGGER_BYTES && mime.startsWith('image/') && mime !== 'image/gif') {
    const compressed = await compressImageBlob(blob)
    if (compressed && compressed.size < blob.size) {
      blob = compressed
      mime = 'image/jpeg'
      fileName = fileName.replace(/\.[a-z0-9]+$/i, '') + '.jpg'
    }
  }
  if (blob.size > ATTACHMENT_MAX_BYTES) {
    throw new Error(mime.startsWith('image/') ? '图片压缩后仍超过 20MB' : '文件不能超过 20MB')
  }

  // 内容寻址：所有上传的二进制都经过 hash，对象键 = sha256/<hex>。
  // 同一内容天然去重（Storage 只存一份），缓存键不可变。
  const sha256 = await sha256Hex(blob)
  const basePath = `sha256/${sha256}`

  // 去重：该内容已在桶里（任意规格/附件引用过）→ 跳过上传，只写元数据
  const { data: existing } = await client
    .from('attachments_meta')
    .select('id')
    .eq('relativePath', basePath)
    .limit(1)

  if (!existing || existing.length === 0) {
    const { error: uploadErr } = await client.storage
      .from(WEB_ATTACHMENT_BUCKET)
      .upload(basePath, blob, { contentType: mime, upsert: true })
    if (uploadErr) throw uploadErr
  }

  const meta: WebAttachmentMeta = {
    id,
    screwSpecId,
    displayName: input.displayName ?? fileName,
    fileName,
    mimeType: mime,
    size: blob.size,
    relativePath: basePath,
    annotations: [],
    sortOrder: 0,
    createdAt: new Date().toISOString(),
    thumbPath: '',
    derivedFrom: input.derivedFrom ?? '',
    sha256,
    updatedAt: new Date().toISOString(),
  }
  // 写元数据（最小头直连，壳内 supabase-js 写请求会 Failed to fetch）。
  // 注意：attachments_meta 仅 thumb_path / derived_from / updated_at 为 snake_case（迁移遗留），其余列均为驼峰。
  const { thumbPath, derivedFrom, sha256: sha, updatedAt: _updatedAt, ...metaRow } = meta
  const metaRes = await minimalRest('POST', '/rest/v1/attachments_meta', {
    ...metaRow,
    thumb_path: thumbPath,
    derived_from: derivedFrom,
    sha256: sha,
  })
  if (!metaRes.ok) {
    // 元数据失败时：仅当本次真的上传了新对象才需要清理（去重命中时对象是共享的，不能删）
    if (!existing || existing.length === 0) {
      await client.storage.from(WEB_ATTACHMENT_BUCKET).remove([basePath])
    }
    throw new Error('附件元数据写入失败(' + metaRes.status + '): ' + metaRes.text.slice(0, 160))
  }
  // 回读校验（GET 通道稳定）：元数据确实存在才算成功
  const { data: back } = await getSupabase()
    .from('attachments_meta')
    .select('id')
    .eq('id', id)
    .maybeSingle()
  if (!back) throw new Error('附件元数据写入未生效（回读不存在），请重试')
  // 本地缓存预热 + 记账：刚上传的内容顺手进缓存并写入 rec（sha256 键自校验），详情页立即免网络展示
  await attCachePut(basePath, blob, mime)
  await attRecPutMany([
    {
      key: basePath,
      metaId: id,
      screwSpecId,
      sha256: contentShaFromKey(basePath),
      metaUpdatedAt: meta.updatedAt,
      size: blob.size,
      lastUsedAt: Date.now(),
    },
  ])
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
    sha256: String(row['sha256'] ?? ''),
    updatedAt: String(row['updated_at'] ?? ''),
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

// ---- 附件本地账本 rec：sha256 + updated_at 双门判定（云端为真源；本地对则用、错则后台替换） ----

/** 一个本地缓存对象（主图或缩略图）的校验账本。 */
interface AttRec {
  key: string // 对象键（relativePath / thumbPath）
  metaId: string
  screwSpecId: string
  /** 缓存实际内容的 sha256（内容寻址键可直接由 key 推出；旧键为下载/校验时实测值；空=未知） */
  sha256: string
  /** 落定本 rec 时的云端 meta.updated_at（时间门哨兵） */
  metaUpdatedAt: string
  size: number
  lastUsedAt: number
}

/** 内容寻址键（sha256/<hex>）内嵌的内容指纹。 */
function contentShaFromKey(path: string): string {
  return path.startsWith('sha256/') ? path.slice('sha256/'.length) : ''
}

/**
 * 缓存命中是否可直接信任：
 * - sha256/… 键：键即内容指纹 → 恒信任；
 * - 旧键：rec.sha256 === meta.sha256（hash 门）；老数据 meta 无 hash → 时间门 rec.metaUpdatedAt===updatedAt。
 */
function isTrusted(path: string, rec: AttRec | undefined, meta: WebAttachmentMeta): boolean {
  if (contentShaFromKey(path)) return true
  if (!rec) return false
  if (meta.sha256) {
    if (!rec.sha256 || rec.sha256 !== meta.sha256) return false
    return true
  }
  if (!meta.updatedAt) return true // 服务端无时间，无从判断 → 信任现有缓存
  return rec.metaUpdatedAt === meta.updatedAt
}

/** 下载（走代理/签名 URL，不做缓存操作）。 */
async function downloadBlobByPath(path: string): Promise<Blob> {
  if (import.meta.env.DEV) {
    const client = getSupabase()
    const { data, error } = await client.storage.from(WEB_ATTACHMENT_BUCKET).createSignedUrl(path, 3600)
    if (error || !data?.signedUrl) throw new Error(error?.message || '无法获取附件下载地址')
    const resp = await fetch(data.signedUrl)
    if (!resp.ok) throw new Error(`附件下载失败 ${resp.status}`)
    return resp.blob()
  }
  const token = await accessToken()
  const resp = await fetch(attCacheUrl(path), token ? { headers: { Authorization: `Bearer ${token}` } } : undefined)
  if (!resp.ok) throw new Error(`附件下载失败 ${resp.status}`)
  return resp.blob()
}

/** 网络下载 → 写缓存 → 记账（rec.sha256 记实际内容；meta 声明与内容不符时留空走时间门防循环）。 */
async function fetchAndCacheWithRec(path: string, meta: WebAttachmentMeta): Promise<Blob> {
  const blob = await downloadBlobByPath(path)
  await attCachePut(path, blob, meta.mimeType || 'application/octet-stream')
  const keySha = contentShaFromKey(path)
  let real = keySha || ''
  if (!keySha) real = await sha256Hex(blob).catch(() => '')
  const prev = await attRecGet<AttRec>(path)
  const safeSha = meta.sha256 ? (real && real === meta.sha256 ? real : '') : real
  await attRecPutMany([
    {
      key: path,
      metaId: meta.id,
      screwSpecId: meta.screwSpecId,
      sha256: safeSha,
      metaUpdatedAt: meta.updatedAt || (prev?.metaUpdatedAt ?? ''),
      size: blob.size,
      lastUsedAt: Date.now(),
    },
  ])
  return blob
}

/** 后台校验/刷新（单对象单飞，读取不阻塞）：hash 不符或老数据时间变 → 网络替换；失败静默留待下次。 */
const bgRefresh = new Map<string, Promise<void>>()
function refreshInBackground(path: string, meta: WebAttachmentMeta): void {
  if (bgRefresh.has(path)) return
  if (typeof navigator !== 'undefined' && navigator.onLine === false) return
  const task = (async () => {
    try {
      const cached = await attCacheMatch(path)
      if (!cached || contentShaFromKey(path)) return
      const rec = await attRecGet<AttRec>(path)
      // hash 门：meta 有 hash → 实测缓存内容是否一致
      if (meta.sha256) {
        const digest = await sha256Hex(cached).catch(() => '')
        if (digest && digest === meta.sha256) {
          await attRecPutMany([
            { key: path, metaId: meta.id, screwSpecId: meta.screwSpecId, sha256: digest, metaUpdatedAt: meta.updatedAt || (rec?.metaUpdatedAt ?? ''), size: cached.size, lastUsedAt: Date.now() },
          ])
          return
        }
      } else if (rec && rec.metaUpdatedAt === meta.updatedAt) {
        return // 老数据时间未变 → 已信任，无事可做
      }
      // 内容与 meta 不符 / rec 缺失 / 老数据时间更新 → 网络替换（新 meta 语义）
      await fetchAndCacheWithRec(path, meta)
    } catch {
      // 静默：离线/弱网本次作罢，下次读取再触发
    } finally {
      bgRefresh.delete(path)
    }
  })()
  bgRefresh.set(path, task)
}

/** 统一解析附件 blob：缓存命中即秒回（对则用；可疑/未知时后台校验替换，不阻塞展示），未命中走网络。 */
async function resolveAttachmentBlob(path: string, meta: WebAttachmentMeta): Promise<Blob> {
  const cached = await attCacheMatch(path)
  if (cached) {
    const rec = await attRecGet<AttRec>(path)
    if (!isTrusted(path, rec, meta)) refreshInBackground(path, meta)
    return cached
  }
  return fetchAndCacheWithRec(path, meta)
}

/** 获取附件二进制：本地持久缓存优先（缓存命中即回），未命中走 CF Worker 代理并写缓存。 */
export async function webDownloadAttachment(meta: WebAttachmentMeta): Promise<Blob> {
  return resolveAttachmentBlob(meta.relativePath, meta)
}

/**
 * 获取附件展示用 object URL：本地持久缓存优先（二次打开零网络）；
 * 缓存可疑时后台校验/替换、本次先展示（离线/弱网也不卡）。调用方负责 revoke。
 */
export async function webAttachmentObjectUrl(meta: WebAttachmentMeta): Promise<string> {
  return URL.createObjectURL(await resolveAttachmentBlob(meta.relativePath, meta))
}

/** 上传 PDF 首页缩略图对象（thumbPath 相对路径），供列表直接展示。 */
export async function webThumbObjectUrl(meta: WebAttachmentMeta): Promise<string> {
  if (!meta.thumbPath) return ''
  return URL.createObjectURL(await resolveAttachmentBlob(meta.thumbPath, meta))
}

/**
 * 引用计数删除：对象键被其他附件元数据引用时只删元数据、保留二进制
 * （内容寻址 + 跨规格共享的前提）。返回被移除的对象键列表（调用方据此清缓存）。
 */
async function removeObjectsIfUnreferenced(paths: string[], excludeMetaId?: string): Promise<string[]> {
  const client = getSupabase()
  const orphan: string[] = []
  for (const p of paths) {
    const { data } = await client
      .from('attachments_meta')
      .select('id')
      .eq('relativePath', p)
      .limit(2)
    const others = (data ?? []).filter((r) => String((r as { id: unknown }).id) !== String(excludeMetaId ?? ''))
    if (others.length === 0) orphan.push(p)
  }
  if (orphan.length > 0) {
    const r = await minimalRest('POST', '/storage/v1/object/' + WEB_ATTACHMENT_BUCKET, { prefixes: orphan })
    if (!r.ok) console.warn('[attachments] 删除 Storage 对象失败（尽力而为）', r.status, r.text.slice(0, 120))
  }
  return orphan
}

/** 删除附件（元数据 + 引用计数删除 Storage 对象 + 本地缓存清理）。 */
export async function webDeleteAttachment(meta: WebAttachmentMeta): Promise<void> {
  // 先删元数据（真源，最小头直连），再按引用计数清理二进制：元数据没了且无其他引用 → 对象成孤儿 → 删。
  const del = await minimalRest('DELETE', '/rest/v1/attachments_meta?id=eq.' + encodeURIComponent(meta.id))
  if (!del.ok) throw new Error('附件元数据删除失败(' + del.status + '): ' + del.text.slice(0, 160))
  const paths = [meta.relativePath, meta.thumbPath].filter((p) => p.length > 0)
  const removed = await removeObjectsIfUnreferenced(paths, meta.id)
  await attCacheEvict(removed)
  await attRecDelete(removed)
}

/**
 * 级联删除某螺丝规格的全部附件（元数据 + 引用计数删除 Storage 对象 + 本地缓存清理）。
 * 对齐桌面端 records.rs delete_for_screw：删除规格时同步清理其附件，不留孤儿。
 */
export async function webCascadeDeleteScrewAttachments(screwSpecId: string): Promise<void> {
  const metas = await webListAttachments(screwSpecId)
  if (metas.length === 0) return
  // 先删元数据（真源，最小头直连），再按引用计数清理二进制：指向对象的其他行没了且无共享引用 → 删对象。
  const del = await minimalRest(
    'DELETE',
    '/rest/v1/attachments_meta?screwSpecId=eq.' + encodeURIComponent(screwSpecId),
  )
  if (!del.ok) throw new Error('附件元数据批量删除失败(' + del.status + '): ' + del.text.slice(0, 160))
  const allPaths = metas.flatMap((m) => [m.relativePath, m.thumbPath]).filter((p) => p.length > 0)
  const removed = await removeObjectsIfUnreferenced(allPaths)
  await attCacheEvict(removed)
  await attRecDelete(removed)
}

/** 更新附件元数据（如标注、排序、显示名）。 */
export async function webUpdateAttachmentMeta(id: string, patch: Partial<WebAttachmentMeta>): Promise<void> {
  const { error } = await getSupabase().from('attachments_meta').update(patch).eq('id', id)
  if (error) throw error
}

// ---- 后台对账（rec/缓存 vs 云端全集）：多删清理 + 删除传播；与前台读路径解耦 ----

/** 全量拉取云端附件 meta（轻量列）。附件量级小（数百行），对账直接全量，不用水位。 */
export async function listAllAttachmentMeta(): Promise<WebAttachmentMeta[]> {
  const { data, error } = await getSupabase()
    .from('attachments_meta')
    .select('id,screwSpecId,displayName,fileName,mimeType,size,relativePath,thumbPath,sha256,updated_at')
    .order('updated_at', { ascending: true })
  if (error) throw error
  return (data ?? []).map(normalizeMeta)
}

/** 缓存存储枚举清理：把本端不在「云端 meta 全集」的缓存对象（含缩略图）删掉（多删）。 */
async function pruneLocalAttachmentCache(keepPaths: Set<string>): Promise<void> {
  try {
    if (typeof caches === 'undefined') return
    const cache = await caches.open(ATT_CACHE_NAME)
    const requests = await cache.keys()
    for (const req of requests) {
      try {
        const url = new URL(req.url)
        if (url.origin !== WEB_ATTACHMENT_PROXY_BASE) continue // 只清理附件代理缓存的条目
        const path = decodeURIComponent(url.pathname.replace(/^\/att\//, ''))
        if (path && !keepPaths.has(path)) await cache.delete(req)
      } catch {
        // 单条解析失败跳过
      }
    }
  } catch {
    // 静默
  }
}

/**
 * 附件缓存对账（云端为真源）：meta 全集 ↔ 本地缓存/rec。
 * 1) rec 里云端已不存在的键 → 删（删除传播 + 多删的账本侧）；
 * 2) Cache Storage 里云端已不存在的对象（含 thumb）→ 删（多删的对象侧）。
 * 不在此处批量下载——补齐交给打开/详情预取，避免启动流量洪峰。
 */
export async function reconcileAttachmentCache(): Promise<void> {
  if (typeof navigator !== 'undefined' && navigator.onLine === false) return
  let metas: WebAttachmentMeta[] = []
  try {
    metas = await listAllAttachmentMeta()
  } catch {
    return // 未登录/离线等：下次再对账
  }
  const keep = new Set<string>()
  for (const m of metas) {
    if (m.relativePath) keep.add(m.relativePath)
    if (m.thumbPath) keep.add(m.thumbPath)
  }
  try {
    const recs = await attRecGetAll<AttRec>()
    const orphan = recs.filter((r) => !keep.has(r.key))
    if (orphan.length > 0) await attRecDelete(orphan.map((r) => r.key))
  } catch {
    // 静默
  }
  await pruneLocalAttachmentCache(keep)
}

/** 最近访问过的规格里，缺图片原图缓存的项在后台补齐（App/Web：避免加载慢；按 1 并发温和推进）。 */
export async function warmRecentAttachmentCaches(): Promise<void> {
  if (typeof navigator !== 'undefined' && navigator.onLine === false) return
  try {
    const recs = await attRecGetAll<AttRec>()
    const specs: string[] = []
    const seen = new Set<string>()
    for (const r of recs) {
      if (!r.screwSpecId || seen.has(r.screwSpecId)) continue
      seen.add(r.screwSpecId)
      specs.push(r.screwSpecId)
      if (specs.length >= 3) break
    }
    for (const spec of specs) {
      let metas: WebAttachmentMeta[] = []
      try {
        const { data, error } = await getSupabase()
          .from('attachments_meta')
          .select('id,screwSpecId,displayName,fileName,mimeType,size,relativePath,thumbPath,sha256,updated_at')
          .eq('screwSpecId', spec)
          .order('createdAt', { ascending: true })
        if (error) throw error
        metas = (data ?? []).map(normalizeMeta)
      } catch {
        continue
      }
      for (const m of metas) {
        if (!m.mimeType?.startsWith('image/')) continue // PDF 大文件不后台预取，点开才下载
        if (contentShaFromKey(m.relativePath) && (await attCacheMatch(m.relativePath))) continue
        if (!(await attCacheMatch(m.relativePath))) {
          try {
            await fetchAndCacheWithRec(m.relativePath, m)
          } catch {
            // 弱网跳过，下次再补
          }
        }
      }
    }
  } catch {
    // 静默
  }
}

/** 启动后台对账入口（登录/同步后跑一次；回前台与恢复网络时也补）：先多删/传播对账，再温和预热最近规格。 */
export function initAttachmentCacheKeeper(): void {
  if (typeof window === 'undefined') return
  let queued = false
  const schedule = (): void => {
    if (queued) return
    queued = true
    window.setTimeout(() => {
      queued = false
      void reconcileAttachmentCache()
        .catch(() => {})
        .finally(() => void warmRecentAttachmentCaches())
    }, 1600)
  }
  window.setTimeout(schedule, 8000) // 避开首屏与首轮数据同步的网络占用
  window.addEventListener('online', schedule)
  window.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') schedule()
  })
  // 数据同步完成事件（sync.ts 的 mold:sync-status done）后对账
  window.addEventListener('mold:sync-status' as keyof WindowEventMap, ((e: Event) => {
    const detail = (e as CustomEvent<{ status?: string }>).detail
    if (detail?.status === 'done') schedule()
  }) as EventListener)
}
