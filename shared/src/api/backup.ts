// Web 版备份降级：桌面端完整备份（ZIP 数据包）依赖文件系统，浏览器用 IndexedDB 快照替代。
// 提供「导出当前全部业务数据为 JSON」与「从 JSON 恢复」，供 DataBackup 页在 Web 端使用。
import { webGetAll, webTableEn } from './crud'
import { upsertTableRows } from './cache'

export interface WebBackupData {
  app: 'mold-management'
  version: string
  exportedAt: string
  tables: Record<string, unknown[]>
}

/** 导出全部业务表数据为 JSON（不含附件二进制）。 */
export async function webExportBackup(): Promise<WebBackupData> {
  const tables: Record<string, unknown[]> = {}
  for (const [cn, en] of Object.entries(webTableEn)) {
    try {
      tables[cn] = await webGetAll(cn)
    } catch {
      tables[cn] = []
    }
    void en
  }
  return {
    app: 'mold-management',
    version: '0.2.1',
    exportedAt: new Date().toISOString(),
    tables,
  }
}

/** 解析备份 JSON 文件（返回结构化数据供恢复）。 */
export function webParseBackup(file: File): Promise<WebBackupData> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => {
      try {
        const data = JSON.parse(String(reader.result)) as WebBackupData
        if (data?.app !== 'mold-management' || !data?.tables) {
          reject(new Error('不是有效的备份文件'))
          return
        }
        resolve(data)
      } catch (e) {
        reject(e)
      }
    }
    reader.onerror = () => reject(new Error('读取备份文件失败'))
    reader.readAsText(file)
  })
}

/** 从备份数据恢复（upsert 到 Supabase，last-write-wins）。返回每表恢复条数。 */
export async function webRestoreBackup(data: WebBackupData): Promise<Record<string, number>> {
  const { getSupabase } = await import('./supabaseClient')
  const summary: Record<string, number> = {}
  for (const [cn, rows] of Object.entries(data.tables)) {
    const en = webTableEn[cn]
    if (!en || !Array.isArray(rows) || rows.length === 0) continue
    const now = new Date().toISOString()
    // 保留快照中的原始 updated_at（备份即历史真值），不强行覆盖为 now。
    // 否则恢复会把旧数据标成最新，导致增量同步水位错乱、甚至覆盖其他端的真实更新。
    const stamped = rows.map((row) => {
      const r = row as Record<string, unknown>
      if (r.updated_at == null || r.updated_at === '') return { ...r, updated_at: now }
      return r
    })
    // 分批 upsert（避免单请求过大）。必须检查 error——supabase-js 不抛异常，
    // 静默失败会造成「恢复成功」的假象（本地写透、云端没变）。任一批失败即中止：
    // 跨表恢复只做一半比全部不做更危险（关联表外键不一致）。
    for (let i = 0; i < stamped.length; i += 200) {
      const { error } = await getSupabase().from(en).upsert(stamped.slice(i, i + 200))
      if (error) {
        console.error(`[backup] 恢复「${cn}」第 ${Math.floor(i / 200) + 1} 批云端写入失败`, error)
        throw new Error(`恢复「${cn}」失败：云端写入被拒绝（${error.message}）`)
      }
    }
    // 恢复会改多张表，写透本地（按 id upsert），保证读取一致。
    await upsertTableRows(cn, stamped)
    summary[cn] = rows.length
  }
  return summary
}
