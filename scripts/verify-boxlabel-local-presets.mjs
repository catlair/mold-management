#!/usr/bin/env node
/**
 * 验证「标签打印 · 产品模板」已改为**仅本机存储、不上云**。
 *
 * 背景（2026-09-17）：
 *   模板原本走云端（Supabase `box_label_preset` + Rust 命令），2026-09-16 出过一次线上事故
 *   （列名 createdAt/created_at 不一致导致读取静默失败 + 没有删除入口）。主人最终定规：
 *   **标签只存储本地，不上云** —— 模板落 localStorage，桌面端 / 桌面 Web 端各自本机一份。
 *
 * 校验三层：
 *   A. 源码不变量：前端不再有任何云端模板调用，删除入口对每一行都可用
 *   B. 行为单测：用假 storage 直接跑真实存储模块（src/utils/boxLabelPresetStore.ts）
 *   C. 云端残留：Rust 侧命令**保留未删**（已发布的 0.2.44 桌面端仍在调用它）
 *
 * 用法：node scripts/verify-boxlabel-local-presets.mjs
 */
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')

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
/** 剔除整行注释后再扫描，避免「解释为什么不用云端」的注释被当成违规代码 */
const stripComments = (s) =>
  s
    .split(/\r?\n/)
    .filter((l) => !/^\s*(\/\/|\*|\/\*)/.test(l))
    .join('\n')

// ───────────────────────── A. 源码不变量 ─────────────────────────
const boxLabelRaw = read('src/views/BoxLabel.vue')
const boxLabel = stripComments(boxLabelRaw)
const storeSrc = read('src/utils/boxLabelPresetStore.ts')
const presetsJson = JSON.parse(read('src/views/box_label_presets.json'))

section('A1. 前端不再读写云端模板')
{
  // 注意排除内置种子文件名 box_label_presets.json（含子串 box_label_preset）
  check(
    "BoxLabel.vue 不再出现表名 'box_label_preset'",
    !boxLabel.includes("'box_label_preset'") && !boxLabel.includes('"box_label_preset"'),
  )
  check('不再调用 invoke(list_box_label_presets)', !boxLabel.includes('list_box_label_presets'))
  check('不再调用 invoke(save_box_label_preset)', !boxLabel.includes('save_box_label_preset'))
  check('不再调用 invoke(delete_box_label_preset)', !boxLabel.includes('delete_box_label_preset'))
  check('不再 import Tauri invoke', !/import \{[^}]*\binvoke\b[^}]*\} from '@tauri-apps\/api\/core'/.test(boxLabel))
  check('不再 import 云端客户端', !boxLabel.includes('web/supabaseClient'))
  check('不再有「云端模板」字样（清单之外的残留）', !boxLabel.includes('云端模板'))
  check('对话框已无「云端不可达/未登录」回退告警', !boxLabel.includes('presetSource'))
}

section('A2. 本机存储接线正确')
{
  check('引用存储模块', boxLabel.includes("from '../utils/boxLabelPresetStore'"))
  check('初始化走 loadPresets(localStorage, 内置种子)', /loadStoredPresets\(localStorage/.test(boxLabel))
  check('保存走 upsertPreset + persistPresets(localStorage)', boxLabel.includes('upsertPreset(presets.value') && boxLabel.includes('persistPresets(localStorage'))
  check('删除走 removePreset + persistPresets(localStorage)', boxLabel.includes('removePreset(presets.value') && boxLabel.includes('persistPresets(localStorage'))
  check('写盘失败会显式报错（不静默成功）', /if \(!persistPresets\(localStorage/.test(boxLabel))
  check('对话框提示「仅保存在本机」', boxLabel.includes('仅保存在本机'))
  check('保存成功提示标注「仅本机」', boxLabel.includes('已保存模板（仅本机）'))
  check('删除确认框说明只影响本机', boxLabel.includes('模板只保存在本机'))
}

section('A3. 删除入口对每一行都可用')
{
  check('删除按钮不再有 v-if="p.id" 限制', !/<t-tooltip v-if="p\.id"/.test(boxLabelRaw))
  check('每行都有删除按钮', /v-for="\(p, i\) in filteredPresets"[\s\S]{0,1200}?@click\.stop="deletePreset\(p\)"/.test(boxLabelRaw))
  check('按钮 tooltip 标注仅本机', boxLabelRaw.includes('删除该模板（仅本机）'))
  check('列表 key 用品号（不再是云端 id）', /:key="p\.repo_no \|\| `preset-\$\{i\}`"/.test(boxLabelRaw))
  check('对话框不再有「刷新」按钮（无云端可刷）', !boxLabelRaw.includes('@click="loadPresets"'))
}

section('A4. 内置种子模板')
{
  check('内置模板 ≥ 2 条', presetsJson.length >= 2, `实际 ${presetsJson.length}`)
  check('每条都有品号', presetsJson.every((p) => !!p.repo_no))
  check('每条 source 标注为出厂内置', presetsJson.every((p) => p.source === '出厂内置'))
  check(
    '首条仍是 CHCQP00264（blankRow 的新增/清空默认值取自首条）',
    presetsJson[0].repo_no === 'CHCQP00264',
    `实际 ${presetsJson[0].repo_no}`,
  )
  check(
    '两条都带 QAD 编码（填模板要用）',
    presetsJson.every((p) => !!p.qad_code),
    presetsJson.map((p) => `${p.repo_no}=${p.qad_code || '∅'}`).join(' '),
  )
}

// ───────────────────────── B. 存储模块单测 ─────────────────────────
section('B1. 行为单测（真实模块 + 假 storage）')
const storeUrl = new URL('../src/utils/boxLabelPresetStore.ts', import.meta.url)
let store
try {
  store = await import(storeUrl.href)
} catch (e) {
  check(`导入 ${path.relative(root, fileURLToPath(storeUrl))}（Node 需支持 TS 类型剥离）`, false, String(e))
}

function fakeStorage() {
  return {
    data: null,
    getItem() {
      return this.data
    },
    setItem(_k, v) {
      this.data = v
    },
  }
}
/** 一个「写就炸」的 storage：模拟隐私模式 / 配额满 */
function brokenStorage() {
  return {
    getItem() {
      return null
    },
    setItem() {
      throw new Error('QuotaExceededError')
    },
  }
}
const p = (repo_no, extra = {}) => ({
  source: '本机保存',
  type: '包装箱标识',
  name_spec: `名称-${repo_no}`,
  repo_no,
  qad_code: '',
  batch_no: '',
  min_pack_qty: '',
  inner_pack_qty: '',
  pack_qty: '',
  company: '',
  print_type: 'qrcode',
  ...extra,
})

if (store) {
  const { loadPresets, savePresets, upsertPreset, removePreset, PRESET_STORAGE_KEY } = store

  // 首次使用：用内置种子初始化并落盘
  const s1 = fakeStorage()
  const first = loadPresets(s1, presetsJson)
  check('首次加载返回内置种子', first.length === presetsJson.length)
  check('首次加载已落盘（否则删空后会「复活」内置模板）', s1.data !== null && s1.data.includes('CHCQP00264'))
  check('落盘键正确', typeof PRESET_STORAGE_KEY === 'string' && PRESET_STORAGE_KEY.length > 0)

  // 用户删空后不得复活
  const s2 = fakeStorage()
  loadPresets(s2, presetsJson)
  savePresets(s2, [])
  check('删空后再次加载为空（内置模板不复活）', loadPresets(s2, presetsJson).length === 0)

  // 只删一条：内置模板不会在下次加载时补回来
  const s3 = fakeStorage()
  const three = loadPresets(s3, [...presetsJson, p('CHCQP00999')])
  const afterDel = removePreset(three, 'CHCQP00264')
  savePresets(s3, afterDel)
  const reloaded = loadPresets(s3, presetsJson)
  check('删除后重新加载不补回内置模板', reloaded.length === afterDel.length && !reloaded.some((x) => x.repo_no === 'CHCQP00264'))

  // upsert 语义
  const list = [p('A'), p('B')]
  const added = upsertPreset(list, p('C'))
  check('新模板追加', added.length === 3 && added[2].repo_no === 'C')
  check('upsert 返回新数组，不改入参', list.length === 2)
  const updated = upsertPreset(added, p('B', { name_spec: '改名' }))
  check('同品号覆盖而不新增', updated.length === 3 && updated[1].name_spec === '改名')
  const spaced = upsertPreset(updated, p('  B  ', { name_spec: '带空格' }))
  check('品号两侧空格视为同一条', spaced.length === 3 && spaced[1].name_spec === '带空格')
  check('覆盖后品号被 trim', spaced[1].repo_no === 'B')

  // 删除
  check('按品号删除', removePreset(list, 'A').length === 1)
  check('删除不存在的品号 = 原样返回', removePreset(list, 'ZZZ').length === 2)
  check('删除品号容错空格', removePreset(list, ' A ').length === 1)

  // 脏数据处理
  const s4 = fakeStorage()
  s4.data = '{ this is not json'
  const broken = loadPresets(s4, presetsJson)
  check('落盘损坏 → 返回空数组而不是抛异常', Array.isArray(broken) && broken.length === 0)
  check('落盘损坏 → 不覆盖原始字符串（留作人工抢救）', s4.data === '{ this is not json')

  const s5 = fakeStorage()
  s5.data = '{"a":1}'
  check('落盘是 JSON 但非数组 → 空数组', loadPresets(s5, presetsJson).length === 0)

  const s6 = fakeStorage()
  s6.data = JSON.stringify([{ name_spec: '没品号' }, null, 42, { repo_no: 'OK' }])
  const filtered = loadPresets(s6, [])
  check('缺品号/非法记录被丢弃，合法记录保留', filtered.length === 1 && filtered[0].repo_no === 'OK')

  const s7 = fakeStorage()
  s7.data = JSON.stringify([{ repoNo: 'X1', nameSpec: '驼峰', qadCode: '999' }])
  const camel = loadPresets(s7, [])[0]
  check('兼容云端驼峰命名（repoNo/nameSpec/qadCode）', camel && camel.name_spec === '驼峰' && camel.qad_code === '999')
  check('缺省字段被补全（type/print_type）', camel && camel.type === '包装箱标识' && camel.print_type === 'qrcode')

  // 写盘失败
  check('写盘失败返回 false（调用方据此报错）', savePresets(brokenStorage(), list) === false)
  const s8 = brokenStorage()
  const fallback = loadPresets(s8, presetsJson)
  check('首次落盘失败仍返回内置模板（本次可用）', fallback.length === presetsJson.length)

  // 往返一致
  const s9 = fakeStorage()
  loadPresets(s9, presetsJson)
  const rt = loadPresets(s9, presetsJson)
  check(
    '序列化往返字段不丢',
    JSON.stringify(rt) === JSON.stringify(loadPresets(s9, presetsJson)) &&
      rt[0].qad_code === presetsJson[0].qad_code &&
      rt[0].min_pack_qty === presetsJson[0].min_pack_qty,
  )
  check('出厂内置模板保留 source=出厂内置', rt.every((x) => x.source === '出厂内置'))
}

// ───────────────────────── C. 云端残留（保留未删） ─────────────────────────
section('C. Rust 侧命令保留（已发布的 0.2.44 桌面端仍在调用）')
{
  const rustSupabase = stripComments(read('src-tauri/src/supabase.rs'))
  const rustLib = stripComments(read('src-tauri/src/lib.rs'))
  check('supabase.rs 仍有 fetch_box_label_presets', rustSupabase.includes('fetch_box_label_presets'))
  check('supabase.rs 仍有 delete_box_label_preset', rustSupabase.includes('delete_box_label_preset'))
  check('lib.rs 仍注册三条命令', ['records::list_box_label_presets,', 'records::save_box_label_preset,', 'records::delete_box_label_preset,'].every((x) => rustLib.includes(x)))
  check('存储模块注释说明云端表未删', storeSrc.includes('box_label_preset'))
}

// ───────────────────────── 汇总 ─────────────────────────
console.log(lines.join('\n'))
console.log(`\n${fail === 0 ? '\u2705' : '\u274c'} 标签模板仅本机存储：${pass} 通过 / ${fail} 失败`)
if (fail > 0) {
  console.log('\n失败项：')
  failures.forEach((f) => console.log(' - ' + f))
}
process.exit(fail === 0 ? 0 : 1)
