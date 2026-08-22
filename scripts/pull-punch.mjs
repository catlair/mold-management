// 拉取云端 punch_info 的 name/spec，核对"规格"列填充情况
const SUPABASE_URL = 'https://xdujtbamwdvayishwzqi.supabase.co'
const SECRET = 'sb_secret_MXiBNUNCDTfuBhhMqUn0kw_CPaBgENd'
const PUBLISHABLE = 'sb_publishable_AFEgUQ864cuarwvsDgBjWA_Ecn1e4B5'

async function pull(table, select, key) {
  const out = []
  let off = 0
  while (true) {
    const r = await fetch(`${SUPABASE_URL}/rest/v1/${table}?select=${select}&limit=1000&offset=${off}`, {
      headers: { apikey: key, Authorization: `Bearer ${key}` },
    })
    if (!r.ok) return { error: `${r.status} ${await r.text()}` }
    const rows = await r.json()
    if (!rows.length) break
    out.push(...rows)
    if (rows.length < 1000) break
    off += 1000
  }
  return { rows: out }
}

let r = await pull('punch_info', 'name,spec', SECRET)
if (r.error && /401|Invalid|unauthorized/i.test(r.error)) r = await pull('punch_info', 'name,spec', PUBLISHABLE)
if (r.error) {
  console.error('ERROR:', r.error)
  process.exit(1)
}
const fs = await import('node:fs')
fs.writeFileSync('scripts/real-punch.json', JSON.stringify(r.rows, null, 2))
const withSpec = r.rows.filter((x) => x.spec && String(x.spec).trim()).length
console.log(`总 ${r.rows.length} 行，有 spec ${withSpec} 行，无 spec ${r.rows.length - withSpec} 行`)
console.log('--- name | spec ---')
for (const x of r.rows) console.log(JSON.stringify([x.name ?? null, x.spec ?? null]))
