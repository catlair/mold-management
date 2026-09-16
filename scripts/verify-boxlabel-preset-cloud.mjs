#!/usr/bin/env node
/**
 * 验证「桌面标签打印 · 云端产品模板」的读/存/删闭环。
 *
 * 背景（2026-09-16 线上事故）：
 *   客户端用 `order=createdAt.asc` 查 box_label_preset，而该表时间列实为 snake_case
 *   的 created_at —— PostgREST 返回 400，模板列表**从未成功读到过云端**；
 *   前端 catch 又静默回退内置 JSON，表现为「保存云端后一刷新就没了」。
 *   同时该表没有任何删除入口，云端模板只能增不能删。
 *
 * 本脚本做两层校验：
 *   A. 源码不变量：两端 order 参数、删除链路是否贯通、是否还有静默吞异常
 *   B. 真实云端闭环：用 service key 建一条临时模板 → 读出 → 删除 → 确认消失
 *      （用 __SELFTEST__ 前缀的品号，跑完自动清理，不留痕）
 *
 * 用法：
 *   node scripts/verify-boxlabel-preset-cloud.mjs            # A + B
 *   node scripts/verify-boxlabel-preset-cloud.mjs --no-live  # 仅 A（离线/无凭据）
 */
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const noLive = process.argv.includes('--no-live')

let pass = 0
let fail = 0
const lines = []
const failures = []
function check(name, cond, extra = '') {
  if (cond) {
    pass++
    lines.push(`  \u2713 ${name}`)
  } else {
    fail++
    failures.push(`${name}${extra ? ' \u2014 ' + extra : ''}`)
    lines.push(`  \u2717 ${name}${extra ? ' \u2014 ' + extra : ''}`)
  }
}
function section(t) {
  lines.push(`\n[${t}]`)
}
const read = (rel) => fs.readFileSync(path.join(root, rel), 'utf8')
// 剔除「整行注释」后再做代码扫描：否则解释这个 bug 的注释本身会被当成违规代码
// （曾因此把 A1 的负向断言判成失败）。
const stripComments = (s) =>
  s
    .split(/\r?\n/)
    .filter((l) => !/^\s*(\/\/|\*|\/\*)/.test(l))
    .join('\n')

// ───────────────────────── A. 源码不变量 ─────────────────────────
const rustSupabase = stripComments(read('src-tauri/src/supabase.rs'))
const rustRecords = stripComments(read('src-tauri/src/records.rs'))
const rustLib = stripComments(read('src-tauri/src/lib.rs'))
const boxLabel = stripComments(read('src/views/BoxLabel.vue'))

section('A1. order 参数必须是真实列名 created_at')
{
  // fetch_box_label_presets 的 URL 片段
  const m = rustSupabase.match(/select=\*&order=([A-Za-z_]+)\.asc[\s\S]{0,200}?box_label_preset/)
  check(
    'Rust：box_label_preset 查询按 created_at 排序',
    /"\{\}\?select=\*&order=created_at\.asc",\s*\n\s*self\.endpoint\("box_label_preset"\)/.test(rustSupabase),
    m ? `实际=${m[1]}` : '未匹配到查询片段',
  )
  check(
    'Rust：不再出现 order=createdAt.asc 查该表',
    !/order=createdAt\.asc[\s\S]{0,200}?box_label_preset/.test(rustSupabase),
  )
  check("前端：BoxLabel 使用 .order('created_at')", boxLabel.includes(".order('created_at')"))
  check("前端：不再使用 .order('createdAt')", !boxLabel.includes(".order('createdAt')"))
  // 防止「顺手改坏」另一张确实叫 "createdAt" 的表
  check(
    'Rust：agent_chat_messages 仍按 "createdAt" 排序（两张表不同名，勿连带改）',
    /sessionId=eq\.\{\}&order=createdAt\.asc/.test(rustSupabase),
  )
}

section('A2. 删除链路贯通（Rust 命令 + 前端入口）')
{
  check(
    'supabase.rs：delete_box_label_preset 存在',
    /pub fn delete_box_label_preset\(&self, id: &str\)/.test(rustSupabase),
  )
  check(
    'supabase.rs：删除用 Prefer: return=representation（否则 RLS 拦下会被误报成功）',
    /delete_box_label_preset[\s\S]{0,900}?return=representation/.test(rustSupabase),
  )
  check(
    'supabase.rs：删除 0 行时返回错误而非成功',
    /delete_box_label_preset[\s\S]{0,1600}?rows\.is_empty\(\)[\s\S]{0,200}?return Err/.test(rustSupabase),
  )
  check(
    'records.rs：delete_box_label_preset 命令存在',
    /pub\(crate\) async fn delete_box_label_preset\(id: String\)/.test(rustRecords),
  )
  check('lib.rs：命令已注册', rustLib.includes('records::delete_box_label_preset,'))
  check("前端：模板对话框调用 invoke('delete_box_label_preset')", boxLabel.includes("invoke('delete_box_label_preset'"))
  check('前端：Web 分支调用 delete()', /\.from\('box_label_preset'\)\s*\n?\s*\.delete\(\)/.test(boxLabel))
  check('前端：删除按钮只在有 id（云端行）时出现', /<t-tooltip v-if="p\.id"/.test(boxLabel))
  check('前端：Preset 带 id 字段', /interface Preset \{[\s\S]{0,300}?id\?: string/.test(boxLabel))
  check('前端：loadPresets 映射了 id', /id: String\(r\.id \?\? ''\)/.test(boxLabel))
}

section('A3. 不再静默吞掉云端读取失败')
{
  check(
    '前端：catch 中记录错误（presetLoadError）',
    /catch \(error\) \{[\s\S]{0,600}?presetLoadError\.value = /.test(boxLabel),
  )
  check('前端：对话框显示回退告警', boxLabel.includes("presetSource === 'fallback'"))
  check(
    '前端：成功拉到空数组时以云端为准（不再保留内置兜底）',
    !/if \(!Array\.isArray\(rows\) \|\| rows\.length === 0\) return/.test(boxLabel),
  )
  check(
    'Rust：模板读取改用常规客户端（quick 的 3s 超时太紧）',
    /pub fn fetch_box_label_presets[\s\S]{0,900}?self\s*\n\s*\.inner\s*\n\s*\.client\s*\n\s*\.get\(url\)/.test(rustSupabase),
  )
}

// ───────────────────── B. 真实云端存/读/删闭环 ─────────────────────
async function live() {
  section('B. 真实云端闭环（临时行，跑完自动清理）')
  const devPath = path.join(root, '.dev')
  if (!fs.existsSync(devPath)) {
    lines.push('  ! 未找到 .dev，跳过实时校验')
    return
  }
  const env = {}
  for (const line of fs.readFileSync(devPath, 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z_]+)\s*=\s*(.*)$/)
    if (m) env[m[1]] = m[2].trim()
  }
  const url = (env.SUPABASE_URL || '').replace(/\/$/, '')
  const anon = env.SUPABASE_PUBLISHABLE_KEY
  const svc = env.SUPABASE_SECRET_KEY
  if (!url || !anon || !svc) {
    lines.push('  ! .dev 缺少 SUPABASE_URL / PUBLISHABLE_KEY / SECRET_KEY，跳过实时校验')
    return
  }
  const REST = `${url}/rest/v1/box_label_preset`
  const H = (key) => ({ apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' })
  const UA = { 'User-Agent': 'mold-management-verify/1.0' }
  const j = async (r) => {
    const t = await r.text()
    try {
      return t ? JSON.parse(t) : null
    } catch {
      return t
    }
  }

  // B1. 旧客户端的 camelCase order —— 兼容列生效后必须是 200
  try {
    const r = await fetch(`${REST}?select=*&order=createdAt.asc`, { headers: { ...H(anon), ...UA } })
    const body = await j(r)
    check(
      `旧客户端 order=createdAt.asc 返回 200 且有数据（HTTP ${r.status}, rows=${Array.isArray(body) ? body.length : 'n/a'}）`,
      r.status === 200 && Array.isArray(body) && body.length > 0,
      r.status !== 200 ? JSON.stringify(body) : '',
    )
  } catch (e) {
    check('旧客户端 order=createdAt.asc 可读', false, String(e))
  }

  // B2. 新代码的 snake_case order
  try {
    const r = await fetch(`${REST}?select=*&order=created_at.asc`, { headers: { ...H(anon), ...UA } })
    const body = await j(r)
    check(
      `新代码 order=created_at.asc 返回 200（HTTP ${r.status}, rows=${Array.isArray(body) ? body.length : 'n/a'}）`,
      r.status === 200 && Array.isArray(body),
      r.status !== 200 ? JSON.stringify(body) : '',
    )
  } catch (e) {
    check('新代码 order=created_at.asc 可读', false, String(e))
  }

  // B3. 存 → 读 → 删 → 确认消失
  const repoNo = `__SELFTEST__${Date.now()}`
  let newId = ''
  try {
    const ins = await fetch(REST, {
      method: 'POST',
      headers: { ...H(svc), ...UA, Prefer: 'return=representation' },
      body: JSON.stringify({
        repoNo,
        nameSpec: '自检临时模板（可删）',
        qadCode: '',
        batchNo: '',
        minPackQty: 1,
        innerPackQty: 1,
        innerPackUnit: '袋',
        packQty: 1,
        company: '',
        printType: 'qrcode',
      }),
    })
    const insBody = await j(ins)
    newId = Array.isArray(insBody) && insBody[0] ? String(insBody[0].id) : ''
    check(`保存：插入临时模板成功（HTTP ${ins.status}）`, ins.ok && !!newId, JSON.stringify(insBody))
  } catch (e) {
    check('保存：插入临时模板成功', false, String(e))
  }

  if (newId) {
    // 读：按品号查，应能命中
    const got = await fetch(`${REST}?select=id,repoNo&repoNo=eq.${encodeURIComponent(repoNo)}`, {
      headers: { ...H(anon), ...UA },
    })
    const gotBody = await j(got)
    check(
      '刷新后仍能读到刚保存的模板（即「保存后刷新就没了」不再复现）',
      got.status === 200 && Array.isArray(gotBody) && gotBody.length === 1,
      JSON.stringify(gotBody),
    )

    // 删：必须拿回被删行
    const del = await fetch(`${REST}?id=eq.${newId}`, {
      method: 'DELETE',
      headers: { ...H(svc), ...UA, Prefer: 'return=representation' },
    })
    const delBody = await j(del)
    check(
      `删除：返回被删行（HTTP ${del.status}, rows=${Array.isArray(delBody) ? delBody.length : 'n/a'}）`,
      del.ok && Array.isArray(delBody) && delBody.length === 1,
      JSON.stringify(delBody),
    )

    // 确认消失
    const after = await fetch(`${REST}?select=id&id=eq.${newId}`, { headers: { ...H(anon), ...UA } })
    const afterBody = await j(after)
    check('删除后已查不到该模板', Array.isArray(afterBody) && afterBody.length === 0, JSON.stringify(afterBody))
  }

  // 兜底清理：任何异常路径都不能把 __SELFTEST__ 留在云端
  try {
    const cleanup = await fetch(`${REST}?repoNo=like.__SELFTEST__*`, {
      method: 'DELETE',
      headers: { ...H(svc), ...UA, Prefer: 'return=representation' },
    })
    const cb = await j(cleanup)
    if (Array.isArray(cb) && cb.length) lines.push(`  · 兜底清理了 ${cb.length} 条残留自检模板`)
  } catch {
    /* 忽略 */
  }
}

if (!noLive) {
  await live()
} else {
  section('B. 真实云端闭环')
  lines.push('  · 已按 --no-live 跳过')
}

if (failures.length) {
  section('失败明细')
  for (const f of failures) lines.push(`  \u2717 ${f}`)
}
lines.push(`\n结果：${pass} 通过 / ${fail} 失败`)

const report = lines.join('\n')
// 直接落盘 UTF-8：Windows 控制台默认 GBK，经 PowerShell 管道转发中文会变乱码
const reportPath = path.join(root, '_tmp_boxlabel_cloud_report.txt')
try {
  fs.writeFileSync(reportPath, report + '\n', 'utf8')
} catch {
  /* 忽略 */
}
console.log(`report: ${reportPath}`)
if (fail) console.log(`FAILED: ${fail}\n` + failures.join('\n'))
process.exit(fail === 0 ? 0 : 1)
