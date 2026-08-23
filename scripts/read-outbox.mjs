// 读取本地 sync_outbox 待推送队列（排查云端推送失败原因）
import { DatabaseSync } from 'node:sqlite'
const db = new DatabaseSync('C:/Users/Administrator/Desktop/mold-data.db', { readOnly: true })
const rows = db
  .prepare("SELECT seq, sheet, op, record_id, retries, substr(COALESCE(last_error,''),1,300) AS err FROM sync_outbox ORDER BY seq")
  .all()
console.log('待推送条数:', rows.length)
for (const r of rows) {
  console.log(`[${r.seq}] ${r.sheet} | ${r.op} | ${r.record_id} | retries=${r.retries}`)
  if (r.err) console.log('   错误:', r.err)
}
db.close()
