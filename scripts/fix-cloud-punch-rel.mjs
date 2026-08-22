// 云端数据修复（螺丝×冲头）：
// 1) 删除孤儿关联 GL0048/49/50/52（screwSpecId 已不存在）
// 2) 为 LS0024（4.2 × 13，主表 punch=JMR T20 D=6.6）补建关联
const SUPABASE_URL = 'https://xdujtbamwdvayishwzqi.supabase.co'
const SECRET = 'sb_secret_MXiBNUNCDTfuBhhMqUn0kw_CPaBgENd'
const PUBLISHABLE = 'sb_publishable_AFEgUQ864cuarwvsDgBjWA_Ecn1e4B5'

async function req(method, path, body, key) {
  const r = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    method,
    headers: {
      apikey: key,
      Authorization: `Bearer ${key}`,
      'Content-Type': 'application/json',
      Prefer: 'return=minimal',
    },
    body: body ? JSON.stringify(body) : undefined,
  })
  if (!r.ok) throw new Error(`${method} ${path}: ${r.status} ${await r.text()}`)
  return r
}
async function select(path, key) {
  const r = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    headers: { apikey: key, Authorization: `Bearer ${key}` },
  })
  if (!r.ok) throw new Error(`GET ${path}: ${r.status} ${await r.text()}`)
  return r.json()
}
// 云端表受 RLS 约束，查询/写入均用 service role key（旁路 RLS）。
const rw = SECRET
const ro = SECRET

const out = []
try {
  // 1) 孤儿关联
  const orphans = await select('punch_screw_rel?select=id,punchId,screwSpecId&id=in.(GL0048,GL0049,GL0050,GL0052)', ro)
  out.push(`孤儿关联当前 ${orphans.length} 条: ${JSON.stringify(orphans)}`)
  if (orphans.length) {
    const ids = orphans.map((o) => o.id).join(',')
    await req('DELETE', `punch_screw_rel?id=in.(${ids})`, null, rw)
    out.push(`已删除孤儿关联: ${ids}`)
  }

  // 2) LS0024 补关联
  const screws = await select('screw_spec?select=id,name,punch&id=eq.LS0024', ro)
  out.push(`LS0024: ${JSON.stringify(screws)}`)
  const rels = await select('punch_screw_rel?select=id,punchId,screwSpecId&screwSpecId=eq.LS0024', ro)
  out.push(`LS0024 已有关联 ${rels.length} 条: ${JSON.stringify(rels)}`)
  if (rels.length === 0 && screws.length) {
    const punchText = String(screws[0].punch || '').trim()
    const punches = await select('punch_info?select=id,name,spec', ro)
    const normalize = (s) => String(s).trim().toLowerCase().replace(/\s+/g, ' ').replace(/[×x*×]/g, '*')
    const matched = punches.find((p) => normalize(p.name) === normalize(punchText)) || punches.find((p) => normalize(p.name).includes(normalize(punchText)) || normalize(punchText).includes(normalize(p.name)))
    if (matched) {
      const all = await select('punch_screw_rel?select=id', ro)
      const max = all.reduce((m, r) => {
        const n = parseInt(String(r.id).replace('GL', ''), 10)
        return Number.isFinite(n) ? Math.max(m, n) : m
      }, 0)
      const newId = `GL${String(max + 1).padStart(4, '0')}`
      await req('POST', 'punch_screw_rel', {
        id: newId,
        punchId: matched.id,
        screwSpecId: 'LS0024',
        isPrimary: false,
        remark: '数据修复：由主表 punch 文本补建关联',
      }, rw)
      out.push(`已补建关联: ${newId} → punchId=${matched.id}（${matched.name} ${matched.spec}）`)
    } else {
      out.push(`未找到匹配冲头: 「${punchText}」`)
    }
  }
} catch (e) {
  out.push(`ERROR: ${e.message}`)
}
console.log(out.join('\n'))
