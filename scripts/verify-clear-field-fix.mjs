/**
 * 验证「清空字段保存后仍保留旧值」的修复。
 *
 * 背景：
 *   TDesign 单选 Select 点「清除」后 v-model 变成 undefined（不是空串）。
 *   见 node_modules/tdesign-vue-next/es/select/select.mjs 的 onClear：
 *     setInnerValue(props2.multiple ? [] : void 0, ...)
 *   而 JSON 序列化会丢弃值为 undefined 的键 → 保存时后端收到的数据里根本没有该列
 *   → 后端只按「收到哪些列」更新 → 该字段保持旧值（清空无效）。
 *
 * 本脚本做三件事：
 *   1) 复现根因：证明 undefined 会被 JSON 序列化丢键，且 TDesign 确实 emit undefined
 *   2) 真实求值：从源码提取 normalizeWriteData / normalizeWritePayload 并执行，断言归一后键被保留为空串
 *   3) 静态核对：两端写入口确实用了归一函数；两端 5 个「历史值下拉」都有 clearable（否则用户没有清除入口）
 *
 * 用法：node scripts/verify-clear-field-fix.mjs
 */
import { readFileSync, existsSync } from 'node:fs'
import { resolve } from 'node:path'

const root = process.cwd()
let pass = 0
let fail = 0
const failures = []

function check(name, ok, detail = '') {
  if (ok) {
    pass++
    console.log(`  ✓ ${name}`)
  } else {
    fail++
    failures.push(`${name}${detail ? ` —— ${detail}` : ''}`)
    console.log(`  ✗ ${name}${detail ? ` —— ${detail}` : ''}`)
  }
}

function read(rel) {
  const p = resolve(root, rel)
  if (!existsSync(p)) {
    check(`文件存在：${rel}`, false, '文件缺失')
    return ''
  }
  return readFileSync(p, 'utf8')
}

/** 从源码里抠出一个具名函数并去掉 TS 类型标注，返回可执行的 JS 函数 */
function extractFn(source, fnName, typeStrip) {
  const re = new RegExp(`function ${fnName}\\([\\s\\S]*?\\n\\}`, 'm')
  const m = source.match(re)
  if (!m) return null
  let code = m[0]
  for (const r of typeStrip) code = code.replace(r, '')
  try {
    return new Function(`return ${code}`)()
  } catch (e) {
    return { __error: e.message }
  }
}

console.log('\n=== 1. 复现根因 ===')

// 1.1 TDesign 清空单选 Select 时确实赋 undefined
const tdesignSel = read('node_modules/tdesign-vue-next/es/select/select.mjs')
const clearAssign = tdesignSel.match(/onClear:[^\n]*\n(?:[^\n]*\n){0,5}?[^\n]*setInnerValue\(([^,]+),/)
check(
  'TDesign 单选 Select 清除时值为 undefined（onClear → setInnerValue(void 0)）',
  !!tdesignSel && /setInnerValue\(props2\.multiple \? \[\] : void 0/.test(tdesignSel),
  clearAssign ? `实际：setInnerValue(${clearAssign[1]})` : '未匹配到 onClear 赋值',
)

// 1.2 undefined 会被 JSON 序列化整键丢弃 —— 这是「清空无效」的直接原因
const dropped = JSON.stringify({ name: 'A', customer: undefined })
check(
  'undefined 值在 JSON 序列化时被整键丢弃（复现 bug 前提）',
  dropped === '{"name":"A"}',
  `实际：${dropped}`,
)

// 1.3 空串则会被保留（这才是「清空」应有的提交形态）
check(
  '空串在 JSON 序列化时被保留',
  JSON.stringify({ name: 'A', customer: '' }) === '{"name":"A","customer":""}',
)

console.log('\n=== 2. 真实求值：归一函数（从源码提取，非副本）===')

const indexSrc = read('src/api/index.ts')
const crudSrc = read('shared/src/api/crud.ts')

const normalizeWriteData = extractFn(indexSrc, 'normalizeWriteData', [
  /:\s*Record<string,\s*any>/g,
  /:\s*any\b/g,
])
check(
  'src/api/index.ts 的 normalizeWriteData 可提取并执行',
  typeof normalizeWriteData === 'function',
  normalizeWriteData && normalizeWriteData.__error ? normalizeWriteData.__error : '',
)

if (typeof normalizeWriteData === 'function') {
  const cleared = normalizeWriteData({ id: 'LS0001', customer: undefined, remark: null, name: 'M3' })
  check('桌面端：undefined → 空串', cleared.customer === '', `实际 ${JSON.stringify(cleared.customer)}`)
  check('桌面端：null → 空串', cleared.remark === '', `实际 ${JSON.stringify(cleared.remark)}`)
  check('桌面端：正常值不被改动', cleared.name === 'M3' && cleared.id === 'LS0001')
  check(
    '桌面端：归一后序列化仍带 customer 列（清空能落到后端）',
    JSON.stringify(cleared).includes('"customer":""'),
    JSON.stringify(cleared),
  )
  check(
    '桌面端：归一不破坏数组（冲头/牙板多选）',
    Array.isArray(normalizeWriteData({ punch: ['a'] }).punch),
  )
}

const normalizeWritePayload = extractFn(crudSrc, 'normalizeWritePayload', [
  /:\s*Record<string,\s*unknown>/g,
])
check(
  'shared/src/api/crud.ts 的 normalizeWritePayload 可提取并执行',
  typeof normalizeWritePayload === 'function',
  normalizeWritePayload && normalizeWritePayload.__error ? normalizeWritePayload.__error : '',
)

if (typeof normalizeWritePayload === 'function') {
  const cleared = normalizeWritePayload({ customer: undefined, plating: null, name: 'M3' })
  check('Web/移动端：undefined → 空串', cleared.customer === '')
  check('Web/移动端：null → 空串', cleared.plating === '')
  check(
    'Web/移动端：归一后序列化仍带 customer 列（PATCH 含该列）',
    JSON.stringify(cleared).includes('"customer":""'),
    JSON.stringify(cleared),
  )
}

console.log('\n=== 3. 静态核对：写入口是否真的用上归一 ===')

check(
  '桌面端 add 用归一后的 payload 调 add_record',
  /const payload = normalizeWriteData\(data\)[\s\S]{0,200}invoke<any>\('add_record', \{ sheetName, item: payload \}\)/.test(
    indexSrc,
  ),
)
check(
  '桌面端 update 用归一后的 payload 调 update_record',
  /const payload = normalizeWriteData\(data\)[\s\S]{0,600}invoke<any>\('update_record', \{ sheetName, id, data: payload \}\)/.test(
    indexSrc,
  ),
)
check(
  'Web 端 webAdd 使用 normalizeWritePayload',
  /export async function webAdd[\s\S]{0,300}normalizeWritePayload\(item\)/.test(crudSrc),
)
check(
  'Web 端 webUpdate 使用 normalizeWritePayload',
  /export async function webUpdate[\s\S]{0,300}normalizeWritePayload\(data\)/.test(crudSrc),
)
check(
  'Web 端 webUpdate 的唯一键查重也用归一值（避免 undefined 覆盖已有值）',
  /const clean = normalizeWritePayload\(data\)[\s\S]{0,600}\.\.\.existing, \.\.\.clean \}, id\)/.test(crudSrc),
)

console.log('\n=== 4. 静态核对：清空入口（clearable）===')

const FIELDS = ['headType', 'threadType', 'wireMaterial', 'plating', 'customer']

const desktopSpec = read('src/views/ScrewSpec.vue')
const mobileSpec = read('mobile-web/src/views/ScrewSpecForm.vue')

function selectTagHasClearable(source, field) {
  const m = source.match(new RegExp(`<t-select[^>]*v-model="form\\.${field}"[^>]*>`, 's'))
  return m ? /\bclearable\b/.test(m[0]) : false
}

for (const f of FIELDS) {
  check(`桌面端「${f}」下拉有清除入口`, selectTagHasClearable(desktopSpec, f))
}
for (const f of FIELDS) {
  check(`移动端「${f}」下拉有清除入口`, selectTagHasClearable(mobileSpec, f))
}

console.log(
  `\n${'='.repeat(46)}\n通过 ${pass} 项，失败 ${fail} 项`,
)
if (fail) {
  console.log('\n失败明细：')
  for (const f of failures) console.log(`  - ${f}`)
}
process.exit(fail ? 1 : 0)
