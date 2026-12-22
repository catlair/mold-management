// 浏览器端本地整表持库（IndexedDB，零第三方依赖），与移动端 Web db_service_web.dart 一致。
// 真源在 Supabase 云端；本地 IndexedDB 保存每张业务表的整表数据，供离线只读 + 快速读取。
// 读取一律走本地库；写操作云端成功后写透本地；同步（sync.ts）负责首次/增量填充与覆盖。
// 桌面端（Tauri）走本地 SQLite，不经此层。
//
// 存储结构：DB `mold-management-cache`，store `tables`（keyPath=table），
// value = { table, rows, savedAt }。savedAt 为保留字段（记录写入时间，不做 TTL 判断）。
// store `backups`（keyPath=id）为同步前快照（C-2），value = { id, createdAt, tables }。
// 语义（C-4）：本地库即「当前视图」——整表数据一次性读写，webGetById 为 O(n) 内存过滤；
// 模具数据量（几千行级）下可接受，不引入二级索引以避免存储结构变更的迁移风险。
import { reportDiagnostics } from '../utils/diagReport'

const DB_NAME = 'mold-management-cache'
const DB_VERSION = 3
const STORE = 'tables'
const BACKUP_STORE = 'backups'
/** 附件缓存账本（rec）：每个本地缓存对象（主图/缩略图）的校验记录（keyPath=对象键）。 */
const ATT_REC_STORE = 'att_rec'
/** 同步前快照保留份数（C-2）。 */
const MAX_SNAPSHOTS = 3

interface StoreEntry {
  table: string
  rows: unknown[]
  savedAt: number
}

interface SyncBackup {
  id: string
  createdAt: number
  tables: Record<string, unknown[]>
}

let dbPromise: Promise<IDBDatabase | null> | null = null

function openDB(): Promise<IDBDatabase | null> {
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
          db.createObjectStore(STORE, { keyPath: 'table' })
        }
        if (!db.objectStoreNames.contains(BACKUP_STORE)) {
          db.createObjectStore(BACKUP_STORE, { keyPath: 'id' })
        }
        if (!db.objectStoreNames.contains(ATT_REC_STORE)) {
          db.createObjectStore(ATT_REC_STORE, { keyPath: 'key' })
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

/** 读取整表。无记录（从未同步）返回 []。IndexedDB 不可用时同样返回 []。 */
export async function getTableRows(table: string): Promise<unknown[]> {
  const db = await openDB()
  if (!db) return []
  try {
    const entry = await new Promise<StoreEntry | undefined>((resolve, reject) => {
      const req = db.transaction(STORE, 'readonly').objectStore(STORE).get(table)
      req.onsuccess = () => resolve(req.result as StoreEntry | undefined)
      req.onerror = () => reject(req.error)
    })
    return entry?.rows ?? []
  } catch {
    return []
  }
}

/** 整表替换（首次/强制全量同步、备份恢复用）。 */
export async function setTableRows(table: string, rows: unknown[]): Promise<void> {
  const db = await openDB()
  if (!db) return
  try {
    const tx = db.transaction(STORE, 'readwrite')
    tx.objectStore(STORE).put({ table, rows, savedAt: Date.now() } as StoreEntry)
    await txDone(tx)
  } catch (e) {
    // 本地持库写失败绝不能静默：同步会假成功而数据没落盘（真实事故：APP 显示同步成功但行数停在旧值）
    reportDiagnostics('sync', `IDB setTableRows failed: ${table} rows=${rows.length} err=${String(e).slice(0, 120)}`)
    throw new Error(`本地存储写入失败（${table}）：${String(e)}`)
  }
}

function sameId(a: unknown, b: unknown): boolean {
  if (a == null || b == null) return false
  return String(a) === String(b)
}

/** 按 id 覆盖/追加（增量同步与单行写透用）。行无 id 时直接追加。 */
export async function upsertTableRows(table: string, rows: unknown[]): Promise<void> {
  if (rows.length === 0) return
  const db = await openDB()
  if (!db) return
  try {
    const tx = db.transaction(STORE, 'readwrite')
    const store = tx.objectStore(STORE)
    const current = (await new Promise<StoreEntry | undefined>((resolve, reject) => {
      const req = store.get(table)
      req.onsuccess = () => resolve(req.result as StoreEntry | undefined)
      req.onerror = () => reject(req.error)
    })) ?? { table, rows: [] as unknown[], savedAt: Date.now() }
    const merged = [...current.rows]
    for (const row of rows) {
      const rowId = (row as Record<string, unknown>)?.id
      const idx = rowId != null ? merged.findIndex((r) => sameId((r as Record<string, unknown>)?.id, rowId)) : -1
      if (idx >= 0) merged[idx] = row
      else merged.push(row)
    }
    store.put({ table, rows: merged, savedAt: Date.now() } as StoreEntry)
    await txDone(tx)
  } catch (e) {
    reportDiagnostics('sync', `IDB upsertTableRows failed: ${table} err=${String(e).slice(0, 120)}`)
    throw new Error(`本地存储写入失败（${table}）：${String(e)}`)
  }
}

/** 删除单行（按 id）。 */
export async function deleteTableRow(table: string, id: string): Promise<void> {
  const db = await openDB()
  if (!db) return
  try {
    const tx = db.transaction(STORE, 'readwrite')
    const store = tx.objectStore(STORE)
    const current = await new Promise<StoreEntry | undefined>((resolve, reject) => {
      const req = store.get(table)
      req.onsuccess = () => resolve(req.result as StoreEntry | undefined)
      req.onerror = () => reject(req.error)
    })
    if (!current) return
    const kept = current.rows.filter((r) => !sameId((r as Record<string, unknown>)?.id, id))
    store.put({ table, rows: kept, savedAt: Date.now() } as StoreEntry)
    await txDone(tx)
  } catch (e) {
    reportDiagnostics('sync', `IDB deleteTableRow failed: ${table}/${id} err=${String(e).slice(0, 120)}`)
    throw new Error(`本地存储删除失败（${table}）：${String(e)}`)
  }
}

/** 按列值删除多行（用于清理关联表、webDeleteWhere）。 */
export async function removeRowsWhere(
  table: string,
  column: string,
  value: string,
): Promise<void> {
  const db = await openDB()
  if (!db) return
  try {
    const tx = db.transaction(STORE, 'readwrite')
    const store = tx.objectStore(STORE)
    const current = await new Promise<StoreEntry | undefined>((resolve, reject) => {
      const req = store.get(table)
      req.onsuccess = () => resolve(req.result as StoreEntry | undefined)
      req.onerror = () => reject(req.error)
    })
    if (!current) return
    const kept = current.rows.filter(
      (r) => !sameId((r as Record<string, unknown>)?.[column], value),
    )
    store.put({ table, rows: kept, savedAt: Date.now() } as StoreEntry)
    await txDone(tx)
  } catch (e) {
    reportDiagnostics('sync', `IDB removeRowsWhere failed: ${table}.${column}=${value} err=${String(e).slice(0, 120)}`)
    throw new Error(`本地存储删除失败（${table}）：${String(e)}`)
  }
}

/** 把表中 column 等于 oldValue 的行改写为 newValue（离线 OL- 换号后修正本地外键引用）。 */
export async function replaceRefsWhere(
  table: string,
  column: string,
  oldValue: string,
  newValue: string,
): Promise<void> {
  const db = await openDB()
  if (!db) return
  try {
    const tx = db.transaction(STORE, 'readwrite')
    const store = tx.objectStore(STORE)
    const current = await new Promise<StoreEntry | undefined>((resolve, reject) => {
      const req = store.get(table)
      req.onsuccess = () => resolve(req.result as StoreEntry | undefined)
      req.onerror = () => reject(req.error)
    })
    if (!current) return
    let changed = false
    const rows = current.rows.map((r) => {
      const row = r as Record<string, unknown>
      if (sameId(row?.[column], oldValue)) {
        changed = true
        return { ...row, [column]: newValue }
      }
      return r
    })
    if (changed) {
      store.put({ table, rows, savedAt: Date.now() } as StoreEntry)
    }
    await txDone(tx)
  } catch {
    // 静默
  }
}

/**
 * 删除本地存在但 id 不在给定集合中的行。
 *
 * ⚠️ 已停用（保留仅供历史排查）：增量同步不再调用它。原用途是「对账云端已删除的行」，
 * 但依据是「云端 id 集合里没有该 id」的**推断**——一旦云端 id 列表不完整
 * （分页中断 / RLS 静默过滤 / 表名映射异常），就会把大量真实数据当孤儿误删且不可逆。
 * 现在云端删除改为标记废弃（deleted_at），已删行 id 恒在云端集合内，
 * 「本地有、云端无」只可能是本地新增/待推送，**不构成删除依据**。
 * 各端改用墓碑行驱动删除（见 sync.ts::pullTable 与 src-tauri/src/sync_cmds.rs）。
 */
export async function deleteRowsNotIn(
  table: string,
  ids: Set<string>,
  protectedIds?: Set<string>,
): Promise<void> {
  const db = await openDB()
  if (!db || ids.size === 0) return
  try {
    const tx = db.transaction(STORE, 'readwrite')
    const store = tx.objectStore(STORE)
    const current = await new Promise<StoreEntry | undefined>((resolve, reject) => {
      const req = store.get(table)
      req.onsuccess = () => resolve(req.result as StoreEntry | undefined)
      req.onerror = () => reject(req.error)
    })
    if (!current) return
    const kept = current.rows.filter((r) => {
      const id = String((r as Record<string, unknown>)?.id ?? '')
      // OL- 行是离线新建、尚待补推换号的记录（必有待同步 op）：不能按「云端不存在」删掉，
      // 否则补推前的一轮同步会把用户离线建的数据当孤儿行清空
      if (id.startsWith('OL-')) return true
      // 显式保护集：本地有待推送 op 的行同样不得按「云端不存在」删掉
      if (protectedIds?.has(id)) return true
      return ids.has(id)
    })
    if (kept.length !== current.rows.length) {
      store.put({ table, rows: kept, savedAt: Date.now() } as StoreEntry)
    }
    await txDone(tx)
  } catch (e) {
    reportDiagnostics('sync', `IDB deleteRowsNotIn failed: ${table} err=${String(e).slice(0, 120)}`)
    throw new Error(`本地存储对账失败（${table}）：${String(e)}`)
  }
}

/** 是否已存在任何已同步数据（供启动同步判断首次 vs 增量）。 */
export async function hasAnyData(): Promise<boolean> {
  const db = await openDB()
  if (!db) return false
  try {
    const keys = await new Promise<IDBValidKey[] | undefined>((resolve, reject) => {
      const req = db.transaction(STORE, 'readonly').objectStore(STORE).getAllKeys()
      req.onsuccess = () => resolve(req.result as IDBValidKey[] | undefined)
      req.onerror = () => reject(req.error)
    })
    return !!keys && keys.length > 0
  } catch {
    return false
  }
}

// ---- 附件缓存账本（rec）通用读写（见 api/attachments.ts；附件缓存非关键路径，失败一律静默） ----
export async function attRecGet<T>(key: string): Promise<T | undefined> {
  const db = await openDB()
  if (!db) return undefined
  try {
    return await new Promise<T | undefined>((resolve, reject) => {
      const req = db.transaction(ATT_REC_STORE, 'readonly').objectStore(ATT_REC_STORE).get(key)
      req.onsuccess = () => resolve(req.result as T | undefined)
      req.onerror = () => reject(req.error)
    })
  } catch {
    return undefined
  }
}

export async function attRecGetAll<T>(): Promise<T[]> {
  const db = await openDB()
  if (!db) return []
  try {
    return (await new Promise<T[] | undefined>((resolve, reject) => {
      const req = db.transaction(ATT_REC_STORE, 'readonly').objectStore(ATT_REC_STORE).getAll()
      req.onsuccess = () => resolve(req.result as T[] | undefined)
      req.onerror = () => reject(req.error)
    })) ?? []
  } catch {
    return []
  }
}

export async function attRecPutMany(records: unknown[]): Promise<void> {
  if (records.length === 0) return
  const db = await openDB()
  if (!db) return
  try {
    const tx = db.transaction(ATT_REC_STORE, 'readwrite')
    const store = tx.objectStore(ATT_REC_STORE)
    for (const r of records) store.put(r)
    await txDone(tx)
  } catch {
    // 静默：附件账本是优化不是依赖
  }
}

export async function attRecDelete(keys: string[]): Promise<void> {
  if (keys.length === 0) return
  const db = await openDB()
  if (!db) return
  try {
    const tx = db.transaction(ATT_REC_STORE, 'readwrite')
    const store = tx.objectStore(ATT_REC_STORE)
    for (const k of keys) store.delete(k)
    await txDone(tx)
  } catch {
    // 静默
  }
}

/** 清空全部本地持库（一般不需要手动调用；登录后同步会整表覆盖）。 */
export async function clearAll(): Promise<void> {
  const db = await openDB()
  if (!db) return
  try {
    const tx = db.transaction(STORE, 'readwrite')
    tx.objectStore(STORE).clear()
    await txDone(tx)
  } catch {
    // 静默
  }
}

/** 同步前快照：把当前本地持库整表快照写入 backups store（保留最近 MAX_SNAPSHOTS 份）。C-2 */
export async function saveSyncBackup(): Promise<string | null> {
  const db = await openDB()
  if (!db) return null
  try {
    const all = await new Promise<StoreEntry[] | undefined>((resolve, reject) => {
      const req = db.transaction(STORE, 'readonly').objectStore(STORE).getAll()
      req.onsuccess = () => resolve(req.result as StoreEntry[] | undefined)
      req.onerror = () => reject(req.error)
    })
    if (!all || all.length === 0) return null
    const tables: Record<string, unknown[]> = {}
    for (const e of all) {
      // 空表也要入快照：否则回滚时（store.clear 后按快照重建）会误删「云端本来就是空」的表。
      tables[e.table] = e.rows
    }
    const id = `sync-${Date.now()}`
    const tx = db.transaction(BACKUP_STORE, 'readwrite')
    const bstore = tx.objectStore(BACKUP_STORE)
    bstore.put({ id, createdAt: Date.now(), tables } as SyncBackup)
    const existing = await new Promise<SyncBackup[] | undefined>((resolve, reject) => {
      const req = bstore.getAll()
      req.onsuccess = () => resolve(req.result as SyncBackup[] | undefined)
      req.onerror = () => reject(req.error)
    })
    if (existing && existing.length > MAX_SNAPSHOTS) {
      const sorted = [...existing].sort((a, b) => a.createdAt - b.createdAt)
      for (const old of sorted.slice(0, sorted.length - MAX_SNAPSHOTS)) bstore.delete(old.id)
    }
    await txDone(tx)
    return id
  } catch {
    return null
  }
}

/** 列出同步前快照（按时间倒序）。C-2 */
export async function listSyncBackups(): Promise<
  { id: string; createdAt: number; tableCount: number; rowCount: number }[]
> {
  const db = await openDB()
  if (!db) return []
  try {
    const all = await new Promise<SyncBackup[] | undefined>((resolve, reject) => {
      const req = db.transaction(BACKUP_STORE, 'readonly').objectStore(BACKUP_STORE).getAll()
      req.onsuccess = () => resolve(req.result as SyncBackup[] | undefined)
      req.onerror = () => reject(req.error)
    })
    return (all ?? [])
      .sort((a, b) => b.createdAt - a.createdAt)
      .map((s) => ({
        id: s.id,
        createdAt: s.createdAt,
        tableCount: Object.keys(s.tables).length,
        rowCount: Object.values(s.tables).reduce((n, r) => n + r.length, 0),
      }))
  } catch {
    return []
  }
}

/** 回滚到最近一次同步前快照（整表替换本地持库）。C-2 */
export async function restoreSyncBackup(): Promise<{
  snapshotId: string
  tableCount: number
  rowCount: number
} | null> {
  const db = await openDB()
  if (!db) return null
  try {
    const all = await new Promise<SyncBackup[] | undefined>((resolve, reject) => {
      const req = db.transaction(BACKUP_STORE, 'readonly').objectStore(BACKUP_STORE).getAll()
      req.onsuccess = () => resolve(req.result as SyncBackup[] | undefined)
      req.onerror = () => reject(req.error)
    })
    if (!all || all.length === 0) return null
    const latest = all.sort((a, b) => b.createdAt - a.createdAt)[0]
    const tx = db.transaction(STORE, 'readwrite')
    const store = tx.objectStore(STORE)
    store.clear()
    let rowCount = 0
    for (const [t, rows] of Object.entries(latest.tables)) {
      store.put({ table: t, rows, savedAt: Date.now() } as StoreEntry)
      rowCount += rows.length
    }
    await txDone(tx)
    // 回滚后必须清空增量水位（last_sync_at:*，与 sync.ts 前缀一致，此处不 import 以避免循环依赖）：
    // 否则残留的新水位会让下次增量同步跳过快照之后的数据，回滚掉的内容永远补不回来。
    try {
      const stale: string[] = []
      for (let i = 0; i < localStorage.length; i++) {
        const k = localStorage.key(i)
        if (k && k.startsWith('last_sync_at:')) stale.push(k)
      }
      for (const k of stale) localStorage.removeItem(k)
    } catch {
      // 存储不可用时忽略（下次 force 全量同样能补齐）
    }
    return {
      snapshotId: latest.id,
      tableCount: Object.keys(latest.tables).length,
      rowCount,
    }
  } catch {
    return null
  }
}
