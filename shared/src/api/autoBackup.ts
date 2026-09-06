// Web 版自动备份与备份记录：IndexedDB 快照 + localStorage 配置（对齐桌面端 backup_mgr 语义）。
// 桌面端备份是文件系统里的 ZIP 联合包；浏览器把全部业务表的本地持库快照存进独立
// IndexedDB 库 mold-management-backups，配置存 localStorage。云端 Supabase 始终为真源：
// 快照用于本机误操作回滚与离线保险；恢复时按主键合并回云端（保留原 updated_at，
// 与 webRestoreBackup 的水位安全语义一致），不删除快照之后新增的数据。
import { getTableRows } from './cache'
import { webTableEn } from './crud'
import { webRestoreBackup } from './backup'

const DB_NAME = 'mold-management-backups'
const DB_VERSION = 1
const STORE = 'snapshots'
const CONFIG_KEY = 'mold_web_backup_config'
const LAST_TRY_KEY = 'mold_web_backup_last_try'

export type WebBackupReason = 'manual' | 'startup' | 'scheduled' | 'pre_restore'

export interface WebAutoBackupConfig {
  enabled: boolean
  intervalHours: number
  keepCount: number
}

export interface WebBackupCreateResult {
  ok: boolean
  skipped: boolean
  id?: string
  message?: string
}

export interface WebBackupMeta {
  id: string
  createdAt: number
  reason: WebBackupReason
  checksum: string
  locked: boolean
  tableCount: number
  rowCount: number
}

interface Snapshot {
  id: string
  createdAt: number
  reason: WebBackupReason
  checksum: string
  locked: boolean
  tables: Record<string, unknown[]>
}

const DEFAULT_CONFIG: WebAutoBackupConfig = { enabled: true, intervalHours: 12, keepCount: 10 }

function clampNum(v: unknown, min: number, max: number, fallback: number): number {
  const n = Number(v)
  if (!Number.isFinite(n)) return fallback
  return Math.min(max, Math.max(min, Math.round(n)))
}

function loadConfig(): WebAutoBackupConfig {
  try {
    const raw = localStorage.getItem(CONFIG_KEY)
    if (!raw) return { ...DEFAULT_CONFIG }
    const parsed = JSON.parse(raw) as Partial<WebAutoBackupConfig>
    return {
      enabled: parsed.enabled !== false,
      intervalHours: clampNum(parsed.intervalHours, 1, 24 * 31, DEFAULT_CONFIG.intervalHours),
      keepCount: clampNum(parsed.keepCount, 1, 200, DEFAULT_CONFIG.keepCount),
    }
  } catch {
    return { ...DEFAULT_CONFIG }
  }
}

function saveConfig(cfg: WebAutoBackupConfig): void {
  try {
    localStorage.setItem(CONFIG_KEY, JSON.stringify(cfg))
  } catch {
    // 存储不可用时静默（本次会话仍用内存配置）
  }
}

export function webGetAutoBackupConfig(): WebAutoBackupConfig {
  return loadConfig()
}

export function webSetAutoBackupConfig(patch: Partial<WebAutoBackupConfig>): WebAutoBackupConfig {
  const merged = {
    ...loadConfig(),
    ...(patch.enabled != null ? { enabled: patch.enabled !== false } : {}),
    ...(patch.intervalHours != null ? { intervalHours: clampNum(patch.intervalHours, 1, 24 * 31, DEFAULT_CONFIG.intervalHours) } : {}),
    ...(patch.keepCount != null ? { keepCount: clampNum(patch.keepCount, 1, 200, DEFAULT_CONFIG.keepCount) } : {}),
  }
  saveConfig(merged)
  return merged
}

let dbPromise: Promise<IDBDatabase | null> | null = null

function openBkDB(): Promise<IDBDatabase | null> {
  if (dbPromise) return dbPromise
  dbPromise = new Promise((resolve) => {
    try {
      if (typeof indexedDB === 'undefined') {
        resolve(null)
        return
      }
      const req = indexedDB.open(DB_NAME, DB_VERSION)
      req.onupgradeneeded = () => {
        const db = req.result
        if (!db.objectStoreNames.contains(STORE)) {
          db.createObjectStore(STORE, { keyPath: 'id' })
        }
      }
      req.onsuccess = () => resolve(req.result)
      req.onerror = () => resolve(null)
      req.onblocked = () => resolve(null)
    } catch {
      resolve(null)
    }
  })
  return dbPromise
}

function txDone(tx: IDBTransaction): Promise<void> {
  return new Promise((resolve, reject) => {
    tx.oncomplete = () => resolve()
    tx.onerror = () => reject(tx.error)
    tx.onabort = () => reject(tx.error)
  })
}

function getAllSnapshots(db: IDBDatabase): Promise<Snapshot[]> {
  return new Promise((resolve, reject) => {
    const req = db.transaction(STORE, 'readonly').objectStore(STORE).getAll()
    req.onsuccess = () => resolve((req.result ?? []) as Snapshot[])
    req.onerror = () => reject(req.error)
  })
}

function getSnapshot(db: IDBDatabase, id: string): Promise<Snapshot | undefined> {
  return new Promise((resolve, reject) => {
    const req = db.transaction(STORE, 'readonly').objectStore(STORE).get(id)
    req.onsuccess = () => resolve(req.result as Snapshot | undefined)
    req.onerror = () => reject(req.error)
  })
}

/** FNV-1a 内容指纹（用于「内容未变化跳过重复备份」，同桌面端 MD5 去重语义）。 */
function checksumOf(tables: Record<string, unknown[]>): string {
  const json = JSON.stringify(tables)
  let h = 0x811c9dc5
  for (let i = 0; i < json.length; i++) {
    h ^= json.charCodeAt(i)
    h = Math.imul(h, 0x01000193)
  }
  return (h >>> 0).toString(16).padStart(8, '0')
}

async function pruneOldSnapshots(): Promise<void> {
  const db = await openBkDB()
  if (!db) return
  const cfg = loadConfig()
  const all = (await getAllSnapshots(db)).sort((a, b) => b.createdAt - a.createdAt)
  let keptUnlocked = 0
  const toDelete: string[] = []
  for (const s of all) {
    if (s.locked) continue
    keptUnlocked++
    if (keptUnlocked > cfg.keepCount) toDelete.push(s.id)
  }
  if (toDelete.length === 0) return
  const tx = db.transaction(STORE, 'readwrite')
  for (const id of toDelete) tx.objectStore(STORE).delete(id)
  await txDone(tx)
}

/**
 * 创建一份全量业务表快照。
 * 与桌面端一致：内容与最近一次备份相同则跳过；超出保留份数时自动清理最旧的未锁定记录。
 */
export async function webCreateBackup(reason: WebBackupReason): Promise<WebBackupCreateResult> {
  try {
    localStorage.setItem(LAST_TRY_KEY, String(Date.now()))
  } catch {
    // 忽略
  }
  const db = await openBkDB()
  if (!db) return { ok: false, skipped: true, message: '浏览器 IndexedDB 不可用，无法创建本地备份' }
  const tables: Record<string, unknown[]> = {}
  let total = 0
  for (const cn of Object.keys(webTableEn)) {
    const rows = await getTableRows(cn)
    tables[cn] = rows
    total += rows.length
  }
  if (total === 0) return { ok: false, skipped: true, message: '暂无本地数据，跳过备份' }
  const checksum = checksumOf(tables)
  const all = await getAllSnapshots(db)
  const latest = all.sort((a, b) => b.createdAt - a.createdAt)[0]
  if (latest && latest.checksum === checksum && latest.reason !== 'pre_restore') {
    return { ok: true, skipped: true, id: latest.id, message: '数据未变化，跳过重复备份' }
  }
  const snap: Snapshot = {
    id: `bk-${Date.now()}-${Math.random().toString(16).slice(2, 8)}`,
    createdAt: Date.now(),
    reason,
    checksum,
    locked: false,
    tables,
  }
  const tx = db.transaction(STORE, 'readwrite')
  tx.objectStore(STORE).put(snap)
  await txDone(tx)
  await pruneOldSnapshots().catch(() => {})
  return { ok: true, skipped: false, id: snap.id }
}

export async function webListBackups(): Promise<WebBackupMeta[]> {
  const db = await openBkDB()
  if (!db) return []
  try {
    const all = await getAllSnapshots(db)
    return all
      .sort((a, b) => b.createdAt - a.createdAt)
      .map((s) => ({
        id: s.id,
        createdAt: s.createdAt,
        reason: s.reason,
        checksum: s.checksum,
        locked: s.locked,
        tableCount: Object.keys(s.tables).length,
        rowCount: Object.values(s.tables).reduce((n, r) => n + r.length, 0),
      }))
  } catch {
    return []
  }
}

export async function webToggleBackupLock(id: string): Promise<boolean> {
  const db = await openBkDB()
  if (!db) throw new Error('浏览器 IndexedDB 不可用')
  const snap = await getSnapshot(db, id)
  if (!snap) throw new Error('备份不存在或已被清理')
  snap.locked = !snap.locked
  const tx = db.transaction(STORE, 'readwrite')
  tx.objectStore(STORE).put(snap)
  await txDone(tx)
  return snap.locked
}

export async function webDeleteBackup(id: string): Promise<void> {
  const db = await openBkDB()
  if (!db) throw new Error('浏览器 IndexedDB 不可用')
  const snap = await getSnapshot(db, id)
  if (!snap) throw new Error('备份不存在或已被清理')
  if (snap.locked) throw new Error('已锁定的备份不能删除，请先解锁')
  const tx = db.transaction(STORE, 'readwrite')
  tx.objectStore(STORE).delete(id)
  await txDone(tx)
}

/**
 * 恢复到指定快照：先自动创建当前数据的 pre_restore 备份（对齐桌面端「恢复前自动备份」），
 * 再把快照按主键合并回云端 Supabase 并写透本地持库。
 */
export async function webRestoreSnapshot(id: string): Promise<Record<string, number>> {
  const db = await openBkDB()
  if (!db) throw new Error('浏览器 IndexedDB 不可用')
  const snap = await getSnapshot(db, id)
  if (!snap) throw new Error('备份不存在或已被清理')
  try {
    await webCreateBackup('pre_restore')
  } catch {
    // 备份失败不阻断恢复（快照数据已在内存中）
  }
  return webRestoreBackup({
    app: 'mold-management',
    version: 'web-snapshot',
    exportedAt: new Date(snap.createdAt).toISOString(),
    tables: snap.tables,
  })
}

async function latestSnapshotAt(): Promise<number | null> {
  const db = await openBkDB()
  if (!db) return null
  try {
    const all = await getAllSnapshots(db)
    if (all.length === 0) return null
    return all.reduce((max, s) => Math.max(max, s.createdAt), 0)
  } catch {
    return null
  }
}

function markTried(): boolean {
  try {
    const last = Number(localStorage.getItem(LAST_TRY_KEY) ?? 0)
    if (Date.now() - last < 60 * 60 * 1000) return false
    localStorage.setItem(LAST_TRY_KEY, String(Date.now()))
    return true
  } catch {
    return true
  }
}

async function tickScheduled(): Promise<void> {
  try {
    const cfg = loadConfig()
    if (!cfg.enabled) return
    const lastAt = await latestSnapshotAt()
    // 从未有快照时交给启动备份处理，避免空库反复尝试
    if (lastAt == null) return
    if (Date.now() - lastAt < cfg.intervalHours * 3600_000) return
    if (!markTried()) return
    await webCreateBackup('scheduled')
  } catch {
    // 静默：自动备份失败不影响业务
  }
}

let autoInitialized = false

/** 启动 Web 自动备份：首轮同步成功后创建启动备份，并按配置间隔做定时备份（页面常开场景）。 */
export function initWebAutoBackup(): void {
  if (autoInitialized || typeof window === 'undefined') return
  autoInitialized = true
  window.addEventListener(
    'mold:data-synced',
    () => {
      setTimeout(async () => {
        try {
          if (!loadConfig().enabled) return
          await webCreateBackup('startup')
        } catch {
          // 静默
        }
      }, 1500)
    },
    { once: true },
  )
  setInterval(() => {
    void tickScheduled()
  }, 10 * 60 * 1000)
  setTimeout(() => {
    void tickScheduled()
  }, 30 * 1000)
}
