// 拉取云端 screw_spec 的 name/punch，分析冲头字段是否带坯料规格（如 12*15）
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

let r = await pull('screw_spec', 'name,punch', SECRET)
if (r.error && /401|Invalid|unauthorized/i.test(r.error)) r = await pull('screw_spec', 'name,punch', PUBLISHABLE)
if (r.error) {
  console.error('ERROR:', r.error)
  process.exit(1)
}
const hasSpecRe = /[\d.]+\s*[×x*×]\s*[\d.]+/
let withSpec = 0
let without = 0
for (const x of r.rows) {
  const raw = x.punch
  const parts = Array.isArray(raw) ? raw : String(raw ?? '').split(/[,，\n]/).map((s) => s.trim()).filter(Boolean)
  if (!parts.length) {
    console.log(JSON.stringify([x.name, '(空)']))
    continue
  }
  for (const p of parts) {
    const has = hasSpecRe.test(p)
    if (has) withSpec++
    else without++
    console.log(JSON.stringify([x.name, p, has ? '带规格' : '无规格']))
  }
}
console.log(`\n冲头条目：带坯料规格 ${withSpec} 条，无规格 ${without} 条`)
