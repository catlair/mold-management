// 全量核对 螺丝规格 ↔ 冲头：主表冗余文本 vs 关联表 vs 冲头信息表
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

const fs = await import('node:fs')
const all = {}
for (const [name, select] of [
  ['punch_screw_rel', 'id,punchId,screwSpecId,isPrimary,remark'],
  ['punch_stock', 'punchId,name,currentStock,safetyStock,status'],
  ['punch_info', 'id,name,spec,material,safetyStock,remark'],
  ['screw_spec', 'id,name,punch,die,externalId'],
]) {
  let r = await pull(name, select, SECRET)
  if (r.error && /401|Invalid|unauthorized/i.test(r.error)) r = await pull(name, select, PUBLISHABLE)
  if (r.error) { console.error(`ERROR ${name}:`, r.error); process.exit(1) }
  all[name] = r.rows
}
fs.writeFileSync('scripts/real-relations.json', JSON.stringify(all, null, 2))

const screws = all.screw_spec
const punches = all.punch_info
const rels = all.punch_screw_rel
const stock = all.punch_stock

console.log('=== 数据规模 ===')
console.log(`screw_spec: ${screws.length} | punch_info: ${punches.length} | punch_screw_rel: ${rels.length} | punch_stock: ${stock.length}`)

// 1. 关联表覆盖度
const relSpecIds = new Set(rels.map(r => r.screwSpecId))
const screwWithRel = screws.filter(s => relSpecIds.has(s.id))
const screwWithPunchText = screws.filter(s => s.punch && s.punch !== '无')
console.log('\n=== 关联覆盖 ===')
console.log(`螺丝规格总: ${screws.length}，有关联记录: ${screwWithRel.length}，有punch文本: ${screwWithPunchText.length}`)
const inTextNotRel = screws.filter(s => s.punch && s.punch !== '无' && !relSpecIds.has(s.id)).map(s => s.name)
const inRelNotText = [...relSpecIds].filter(id => !screws.some(s => s.id === id))
console.log(`有punch文本但无关联记录(${inTextNotRel.length}): ${inTextNotRel.slice(0, 15).join(', ')}`)
console.log(`关联表指向不存在的screw(${inRelNotText.length}): ${inRelNotText.slice(0, 10).join(', ')}`)

// 2. 主表文本 vs 关联表冲头名 一致性
function normPunch(s) { return String(s ?? '').trim() }
console.log('\n=== 主表punch文本 vs 关联表 ===')
for (const s of screws) {
  const relNames = rels.filter(r => r.screwSpecId === s.id).map(r => punches.find(p => p.id === r.punchId)?.name ?? r.punchId)
  const text = normPunch(s.punch)
  if (!text) continue
  const matched = relNames.find(n => {
    const a = normPunch(n)
    return a === text || text.startsWith(a + ' ') || a.startsWith(text + ' ')
  })
  const flag = relNames.length === 0 ? '【无关联】' : (matched ? '' : '【不一致】')
  if (flag) console.log(`${s.name} | 主表: ${text} | 关联: ${relNames.join(',') || '∅'} ${flag}`)
}

// 3. punch_stock 与 punch_info 名称一致性
console.log('\n=== punch_stock vs punch_info ===')
const infoByName = {}
for (const p of punches) infoByName[normPunch(p.name)] = p
for (const st of stock) {
  const info = punches.find(p => p.id === st.punchId)
  if (info && normPunch(info.name) !== normPunch(st.name)) {
    console.log(`id=${st.punchId} | info.name=${info.name} | stock.name=${st.name} 【不一致】`)
  }
}
const stockNames = new Set(stock.map(s => s.name))
const infoNames = new Set(punches.map(p => p.name))
const stockWithoutInfo = [...stockNames].filter(n => ![...infoNames].some(inm => normPunch(inm) === normPunch(n)))
if (stockWithoutInfo.length) console.log(`stock 中找不到对应 info 的 name(${stockWithoutInfo.length}): ${stockWithoutInfo.join(', ')}`)
console.log('核对完成')
