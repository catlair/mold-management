// 拉取云端真实牙板(die_info)名称。用法：node scripts/pull-die-names.mjs
const SUPABASE_URL = 'https://xdujtbamwdvayishwzqi.supabase.co'
const SECRET = 'sb_secret_MXiBNUNCDTfuBhhMqUn0kw_CPaBgENd'
const PUBLISHABLE = 'sb_publishable_AFEgUQ864cuarwvsDgBjWA_Ecn1e4B5'

async function pull(table, key) {
  const out = []
  let offset = 0
  while (true) {
    const url = `${SUPABASE_URL}/rest/v1/${table}?select=name&limit=1000&offset=${offset}`
    const res = await fetch(url, { headers: { apikey: key, Authorization: `Bearer ${key}` } })
    if (!res.ok) return { error: `${res.status} ${await res.text()}` }
    const rows = await res.json()
    if (!rows.length) break
    out.push(...rows.map((r) => r.name))
    if (rows.length < 1000) break
    offset += 1000
  }
  return { names: out }
}

let r = await pull('die_info', SECRET)
if (r.error && /401|Invalid|unauthorized/i.test(r.error)) r = await pull('die_info', PUBLISHABLE)
if (r.error) {
  console.error('DIE_INFO ERROR:', r.error)
  process.exit(1)
}
const fs = await import('node:fs')
const uniq = [...new Set(r.names)].filter(Boolean).sort()
fs.writeFileSync('scripts/real-die-names.json', JSON.stringify(uniq, null, 2))
console.log(`===== DIE_INFO: 总 ${r.names.length} 条，去重 ${uniq.length} 条 =====`)
console.log(uniq.join('\n'))
