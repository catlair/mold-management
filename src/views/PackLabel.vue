<template>
  <div class="pack-label-page">
    <header class="page-header">
      <h1>包装标签</h1>
      <p class="muted">合格证标签（A4 每页 4×7 = 28 张）→ 录入数据 → 打印</p>
    </header>

    <section class="global-config">
      <div class="config-form">
        <div class="config-item">
          <label class="field-label">公司名</label>
          <t-input v-model="companyName" style="width: 260px" placeholder="请输入公司名称" />
        </div>
        <div class="form-actions">
          <t-button @click="handlePrint" theme="primary" :loading="printing">打印</t-button>
          <t-button @click="resetForm" variant="outline">清空</t-button>
        </div>
      </div>
    </section>

    <section class="rows-editor">
      <div class="editor-toolbar">
        <span class="editor-title">标签数据（共 {{ totalPrintQty }} 张）</span>
        <div class="toolbar-actions">
          <t-button @click="openPresetDialog" theme="success" variant="outline" size="small">
            <template #icon><t-icon name="folder-open" /></template>
            从模板新增
          </t-button>
          <t-button @click="addRow" theme="primary" variant="outline" size="small">
            <template #icon><t-icon name="add" /></template>
            新增一行
          </t-button>
        </div>
      </div>

      <div v-if="rows.length === 0" class="rows-empty">暂无标签，点击「从模板新增」或「新增一行」</div>
      <div v-else class="rows-list">
        <div v-for="(row, i) in rows" :key="i" class="row-card">
          <div class="row-head">
            <span class="row-index">标签 {{ i + 1 }}</span>
            <div class="row-actions">
              <t-button theme="warning" variant="outline" size="small" :loading="savingPreset" @click="saveRowAsPreset(row)">存为模板</t-button>
              <t-button theme="danger" variant="text" size="small" @click="rows.splice(i, 1)">删除</t-button>
            </div>
          </div>
          <div class="row-fields">
            <div class="field field-repo">
              <label class="field-label">品号</label>
              <t-input v-model="row.repo_no" placeholder="品号" />
            </div>
            <div class="field field-name">
              <label class="field-label">名称</label>
              <t-input v-model="row.name" placeholder="名称" />
            </div>
            <div class="field field-qty">
              <label class="field-label">数量（PCS）</label>
              <t-input-number v-model="row.qty" :min="0" :step="100" theme="column" />
            </div>
            <div class="field field-batch">
              <label class="field-label">批号</label>
              <t-input v-model="row.batch_no" placeholder="批号" />
            </div>
            <div class="field field-copies">
              <label class="field-label">打印张数（每页 28）</label>
              <t-input-number v-model="row.copies" :min="1" :max="9999" :step="PER_PAGE" theme="column" @click.capture="onCopiesStepClick($event, row)" />
            </div>
          </div>
        </div>
      </div>
    </section>

    <section class="preview-section">
      <h2 class="preview-title">
        打印预览
        <span class="preview-count">共 {{ totalPrintQty }} 张（每行只预览 1 张）</span>
      </h2>
      <div v-if="rows.length" class="preview-grid">
        <div v-for="(row, i) in rows" :key="i" class="preview-label">
          <table>
            <colgroup><col style="width: 35%" /><col style="width: 29%" /><col style="width: 36%" /></colgroup>
            <tbody>
            <tr class="pl-title"><td colspan="3">合格证</td></tr>
            <tr><td>品号:</td><td colspan="2" class="pl-center">{{ row.repo_no }}</td></tr>
            <tr class="pl-name-row"><td>名称:</td><td colspan="2" class="pl-center pl-name">{{ row.name }}</td></tr>
            <tr><td>数量:</td><td class="pl-center">{{ row.qty }}</td><td>PCS</td></tr>
            <tr><td colspan="3" class="pl-batch">批号：　{{ row.batch_no }}</td></tr>
            <tr><td colspan="3" class="pl-center pl-company">{{ companyName }}</td></tr>
            </tbody>
          </table>
        </div>
      </div>
      <div v-else class="rows-empty">暂无标签</div>
    </section>

    <!-- 产品模板选择 -->
    <t-dialog v-model:visible="presetDialogVisible" header="从产品模板新增" width="min(92vw, 560px)">
      <div class="preset-dialog-body">
        <t-input v-model="presetKeyword" placeholder="搜索产品名称 / 品号 / QAD 编码" clearable class="preset-search" />
        <div class="preset-list">
          <button
            v-for="p in filteredPresets"
            :key="p.repo_no"
            type="button"
            class="preset-item"
            @click="choosePreset(p)"
          >
            <div class="preset-item-name">{{ p.name_spec }}</div>
            <div class="preset-item-meta">
              品号 {{ p.repo_no }}<template v-if="p.qad_code"> · QAD {{ p.qad_code }}</template>
              <template v-if="p.min_pack_qty"> · {{ p.min_pack_qty }}</template>
            </div>
          </button>
          <div v-if="filteredPresets.length === 0" class="preset-empty">未找到匹配的产品模板</div>
        </div>
      </div>
      <template #footer>
        <t-button @click="presetDialogVisible = false">关闭</t-button>
      </template>
    </t-dialog>
  </div>
</template>

<script setup lang="ts">
import { computed, onMounted, reactive, ref, watch } from 'vue'
import { MessagePlugin } from 'tdesign-vue-next'
import { invoke } from '@tauri-apps/api/core'
import presetsData from './box_label_presets.json'
import { boxLabelPresetApi, packLabelFormApi, companyInfoApi } from '../api'
import {
  normalizePreset,
  upsertPreset,
  SOURCE_BUILTIN,
  SOURCE_LOCAL,
  type BoxLabelPreset,
} from '../utils/boxLabelPresetStore'

interface PackLabelRow {
  repo_no: string
  name: string
  qty: number
  batch_no: string
  copies: number
}

const STORAGE_KEY = 'pack-label-form-v1'
const PER_PAGE = 28

interface PersistedState {
  companyName: string
  rows: PackLabelRow[]
}

function parsePersisted(raw: string | null): PersistedState | null {
  try {
    if (!raw) return null
    const data = JSON.parse(raw)
    if (!data || !Array.isArray(data.rows)) return null
    return data
  } catch {
    return null
  }
}

// 录入数据存 SQLite meta 表（随数据文件 / 备份 / 完整数据包一起走），不再放 localStorage。
// 公司名称来自全局设置（配置管理 → 系统与外观 → 公司信息），不再硬编码默认值
const companyName = ref('')
// 公司代码本页不用，但读写全局公司信息时要保留它（别被覆盖成空）
const companyCode = ref('')
// 首次进入 / 刷新后默认是空列表（不自动加空行）；要加用「从模板新增」或「新增一行」
const rows = reactive<PackLabelRow[]>([])

function emptyRow(): PackLabelRow {
  return { repo_no: '', name: '', qty: 0, batch_no: '', copies: PER_PAGE }
}

async function loadPersistedForm() {
  let raw: string | null = null
  try {
    raw = await packLabelFormApi.get()
  } catch (e) {
    console.warn('读取包装标签数据失败', e)
  }
  if (raw === null) {
    // 一次性迁移：旧 localStorage 里的录入数据搬进数据库，再删掉旧键
    try {
      const legacy = localStorage.getItem(STORAGE_KEY)
      const data = parsePersisted(legacy)
      if (data) {
        raw = legacy
        await packLabelFormApi.save(legacy as string)
        localStorage.removeItem(STORAGE_KEY)
      }
    } catch { /* ignore */ }
  }
  const data = parsePersisted(raw)
  if (data) {
    companyName.value = data.companyName || companyName.value
    // 存的是空数组（清空过）就恢复成 0 行；之前 length 为 0 时不覆盖，会留着一个初始空行
    rows.splice(0, rows.length, ...data.rows)
  }
  // 全局公司信息（配置管理 → 系统与外观 → 公司信息）：有就用全局；
  // 没有就把旧数据里的公司名迁移成全局设置
  try {
    const infoRaw = await companyInfoApi.get()
    const info = infoRaw ? JSON.parse(infoRaw) : null
    if (info && (info.name || info.code)) {
      if (info.name) companyName.value = info.name
      if (info.code) companyCode.value = info.code
    } else if (companyName.value) {
      await companyInfoApi.save(JSON.stringify({ name: companyName.value, code: companyCode.value }))
    }
  } catch (e) {
    console.warn('读取公司信息失败', e)
  }
}

let saveTimer: ReturnType<typeof setTimeout> | null = null
function schedulePersist() {
  if (saveTimer) clearTimeout(saveTimer)
  saveTimer = setTimeout(() => {
    packLabelFormApi.save(JSON.stringify({ companyName: companyName.value, rows: rows.map(r => ({ ...r })) }))
      .catch((e) => {
        console.error('保存包装标签数据失败', e)
        MessagePlugin.error('保存包装标签数据失败：' + (e instanceof Error ? e.message : String(e)))
      })
    // 公司名同步写进全局设置（与配置管理里的公司信息是同一份）
    companyInfoApi.save(JSON.stringify({ name: companyName.value, code: companyCode.value })).catch(() => {})
  }, 300)
}

watch(
  () => [companyName.value, rows.map(r => ({ ...r }))],
  () => schedulePersist(),
  { deep: true },
)

// 打印张数 ± 按钮：按「每页 28 张」吸附到上/下一个整页
// 例如输入 30 再点 + → 56（不是 58）；点 − → 28
function onCopiesStepClick(event: Event, row: PackLabelRow) {
  const target = event.target as HTMLElement | null
  if (!target) return
  const isIncrease = !!target.closest('.t-input-number__increase')
  const isDecrease = !!target.closest('.t-input-number__decrease')
  if (!isIncrease && !isDecrease) return
  event.preventDefault()
  event.stopPropagation()
  const step = PER_PAGE
  const cur = Math.max(0, Math.floor(Number(row.copies) || 0))
  if (isIncrease) {
    row.copies = (Math.floor(cur / step) + 1) * step
  } else {
    row.copies = Math.max(1, (Math.ceil(cur / step) - 1) * step)
  }
}

const totalPrintQty = computed(() =>
  rows.reduce((n, r) => n + Math.max(1, Math.floor(Number(r.copies) || 1)), 0),
)

function addRow() {
  rows.push(emptyRow())
}

function resetForm() {
  // 清空 = 一行都不留（之前会留一个空行，看着像「多出来一行」）
  rows.splice(0, rows.length)
  // 公司名是全局设置，清空标签不改它
  MessagePlugin.success('已清空')
}

// ====== 产品模板（与包装箱标识共用同一份本机产品模板） ======
const presets = ref<BoxLabelPreset[]>([])
const presetDialogVisible = ref(false)
const presetKeyword = ref('')

function parsePresetsJson(raw: string): BoxLabelPreset[] {
  try {
    const data = JSON.parse(raw)
    if (!Array.isArray(data)) return []
    return data.map(d => normalizePreset(d)).filter((p): p is BoxLabelPreset => !!p)
  } catch {
    return []
  }
}

async function loadPresets() {
  try {
    const raw = await boxLabelPresetApi.get()
    if (raw === null) {
      // 还没初始化过产品模板：显示出厂内置（不写库，交给包装箱标识页初始化）
      presets.value = (presetsData as unknown[])
        .map(s => normalizePreset(s, SOURCE_BUILTIN))
        .filter((p): p is BoxLabelPreset => !!p)
    } else {
      presets.value = parsePresetsJson(raw)
    }
  } catch {
    presets.value = []
  }
}

const filteredPresets = computed(() => {
  const kw = presetKeyword.value.trim().toLowerCase()
  if (!kw) return presets.value
  return presets.value.filter(p =>
    [p.name_spec, p.repo_no, p.qad_code].some(v => String(v ?? '').toLowerCase().includes(kw)),
  )
})

function openPresetDialog() {
  presetKeyword.value = ''
  presetDialogVisible.value = true
}

function parseQtyText(v: string): number {
  const m = String(v ?? '').replace(/,/g, '').match(/[\d.]+/)
  return m ? Math.round(parseFloat(m[0])) : 0
}

// 存为模板（和包装箱标识的「存为模板」是同一份产品模板，按品号 upsert）
const savingPreset = ref(false)
async function saveRowAsPreset(row: PackLabelRow) {
  const repo = String(row.repo_no || '').trim()
  if (!repo) {
    MessagePlugin.warning('品号为空，无法保存模板')
    return
  }
  savingPreset.value = true
  try {
    const existing = presets.value.find(p => p.repo_no.trim() === repo)
    const preset: BoxLabelPreset = {
      ...(existing || { source: SOURCE_LOCAL, type: '包装箱标识', qad_code: '', batch_no: '', inner_pack_qty: '', pack_qty: '', print_type: 'qrcode' }),
      source: existing?.source || SOURCE_LOCAL,
      name_spec: row.name,
      repo_no: repo,
      min_pack_qty: row.qty ? `${row.qty}PCS` : '',
      company: companyName.value,
      savedAt: new Date().toISOString(),
    }
    const next = upsertPreset(presets.value, preset)
    await boxLabelPresetApi.save(JSON.stringify(next))
    presets.value = next
    MessagePlugin.success(`已保存模板：${repo}`)
  } catch (e) {
    MessagePlugin.error('保存模板失败：' + (e instanceof Error ? e.message : String(e)))
  } finally {
    savingPreset.value = false
  }
}

function choosePreset(p: BoxLabelPreset) {
  rows.push({
    repo_no: p.repo_no,
    name: p.name_spec,
    qty: parseQtyText(p.min_pack_qty),
    batch_no: p.batch_no || '',
    copies: PER_PAGE,
  })
  presetDialogVisible.value = false
}

onMounted(async () => {
  await loadPresets()
  await loadPersistedForm()
})

// ====== 打印 ======
const printing = ref(false)

function escapeHtml(s: string): string {
  return String(s ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
}

function buildPrintHtml(): string {
  const css = `
    * { box-sizing: border-box; margin: 0; padding: 0; }
    @page { size: A4 portrait; margin: 0; }
    body { font-family: SimSun, '宋体', serif; color: #000; background: #fff; }
    .page {
      width: 210mm; height: 297mm; padding: 5mm;
      display: grid; grid-template-columns: repeat(4, 1fr); grid-template-rows: repeat(7, 1fr);
      column-gap: 4mm; row-gap: 4mm; overflow: hidden; page-break-after: always;
    }
    .page:last-child { page-break-after: auto; }
    .label { overflow: hidden; }
    .label table { width: 100%; height: 100%; border-collapse: collapse; table-layout: fixed; }
    .label td { border: 0.5pt solid #000; text-align: center; vertical-align: middle; font-size: 10pt; line-height: 1.15; padding: 0 0.5mm; overflow: hidden; }
    .label tr.t-title td { font-size: 12pt; }
    .label tr.t-name td { font-size: 9pt; }
    .label tr.t-name td.name { word-break: break-all; }
    .label tr.t-batch td, .label tr.t-company td { font-size: 9pt; }
    .label tr.t-batch td { text-align: left; }
    .label tr.t-qty td.qty { text-align: center; }
  `
  const expanded: PackLabelRow[] = []
  for (const r of rows) {
    const n = Math.max(1, Math.floor(Number(r.copies) || 1))
    for (let i = 0; i < n; i++) expanded.push(r)
  }
  const pages: string[] = []
  for (let i = 0; i < expanded.length; i += PER_PAGE) {
    const chunk = expanded.slice(i, i + PER_PAGE)
    const labels = chunk.map(r => `
      <div class="label">
        <table>
          <colgroup><col style="width:35%"><col style="width:29%"><col style="width:36%"></colgroup>
          <tbody>
            <tr class="t-title"><td colspan="3">合格证</td></tr>
            <tr><td>品号:</td><td colspan="2">${escapeHtml(r.repo_no)}</td></tr>
            <tr class="t-name"><td>名称:</td><td colspan="2" class="name">${escapeHtml(r.name)}</td></tr>
            <tr class="t-qty"><td>数量:</td><td class="qty">${escapeHtml(String(r.qty))}</td><td>PCS</td></tr>
            <tr class="t-batch"><td colspan="3">批号：&nbsp;&nbsp;&nbsp;${escapeHtml(r.batch_no)}</td></tr>
            <tr class="t-company"><td colspan="3">${escapeHtml(companyName.value)}</td></tr>
          </tbody>
        </table>
      </div>`).join('')
    pages.push(`<div class="page">${labels}</div>`)
  }
  return `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><title>包装标签</title><style>${css}</style></head><body>${pages.join('')}</body></html>`
}

async function handlePrint() {
  if (rows.length === 0) {
    MessagePlugin.warning('请添加标签数据')
    return
  }
  const invalid = rows.findIndex(r => !String(r.repo_no || '').trim() || !String(r.name || '').trim() || !String(r.batch_no || '').trim())
  if (invalid >= 0) {
    MessagePlugin.warning(`第 ${invalid + 1} 行：品号 / 名称 / 批号不能为空`)
    return
  }
  const badQty = rows.findIndex(r => !(Number(r.qty) > 0))
  if (badQty >= 0) {
    MessagePlugin.warning(`第 ${badQty + 1} 行：数量（PCS）必须大于 0`)
    return
  }
  const badCopies = rows.findIndex(r => !(Number(r.copies) >= 1))
  if (badCopies >= 0) {
    MessagePlugin.warning(`第 ${badCopies + 1} 行：打印张数至少为 1`)
    return
  }
  printing.value = true
  try {
    const html = buildPrintHtml()
    // macOS WKWebView 不支持 window.print()：走 Tauri 原生 NSPrintOperation 打印。
    if (/Mac/i.test(navigator.platform || navigator.userAgent)) {
      await invoke('print_html_window', { html })
      return
    }
    const iframe = document.createElement('iframe')
    iframe.style.position = 'fixed'
    iframe.style.right = '0'
    iframe.style.bottom = '0'
    iframe.style.width = '0'
    iframe.style.height = '0'
    iframe.style.border = '0'
    document.body.appendChild(iframe)
    const doc = iframe.contentWindow!.document
    doc.write(html)
    doc.close()
    iframe.contentWindow!.focus()
    await new Promise(resolve => setTimeout(resolve, 300))
    iframe.contentWindow!.print()
    setTimeout(() => iframe.remove(), 500)
  } catch (error) {
    MessagePlugin.error('打印失败：' + (error instanceof Error ? error.message : String(error)))
  } finally {
    printing.value = false
  }
}

</script>

<style scoped>
.pack-label-page { padding: 16px 20px 40px; display: flex; flex-direction: column; gap: 16px; }
.page-header h1 { margin: 0 0 4px; font-size: 20px; }
.page-header .muted { margin: 0; color: var(--text-muted); font-size: 12px; }

.global-config { background: var(--card-bg); border-radius: 8px; padding: 12px 16px; }
.config-form { display: flex; align-items: flex-end; gap: 16px; flex-wrap: wrap; }
.config-item { display: flex; flex-direction: column; gap: 4px; }
.form-actions { margin-left: auto; display: flex; gap: 8px; }
.field-label { font-size: 12px; color: var(--text-muted); }

.rows-editor { background: var(--card-bg); border-radius: 8px; padding: 12px 16px; }
.editor-toolbar { display: flex; align-items: center; justify-content: space-between; margin-bottom: 10px; }
.editor-title { font-size: 14px; font-weight: 600; }
.toolbar-actions { display: flex; gap: 8px; }
.rows-empty { color: var(--text-muted); font-size: 13px; padding: 12px 0; }
.rows-list { display: flex; flex-direction: column; gap: 10px; }
.row-card { border: 1px solid var(--border); border-radius: 8px; padding: 8px 12px 12px; }
.row-head { display: flex; align-items: center; justify-content: space-between; margin-bottom: 6px; }
.row-actions { display: flex; align-items: center; gap: 6px; }
.row-index { font-size: 12px; font-weight: 600; color: var(--text-primary); }
.row-fields { display: flex; gap: 12px; flex-wrap: wrap; align-items: flex-end; }
.field { display: flex; flex-direction: column; gap: 4px; }
.field-repo { width: 140px; }
.field-name { flex: 1 1 260px; min-width: 200px; }
.field-qty { width: 130px; }
.field-batch { width: 150px; }
.field-copies { width: 110px; }

.preview-section { background: var(--card-bg); border-radius: 8px; padding: 12px 16px; }
.preview-title { font-size: 16px; margin: 0 0 10px; }
.preview-count { font-size: 12px; font-weight: 400; color: var(--text-muted); margin-left: 8px; }
.preview-grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 10px; }
.preview-label { border: 1px solid #555; background: #fff; color: #000; overflow: hidden; aspect-ratio: 47 / 37.6; font-family: SimSun, '宋体', serif; }
.preview-label table { width: 100%; height: 100%; border-collapse: collapse; table-layout: fixed; }
.preview-label td { border: 1px solid #333; text-align: center; vertical-align: middle; font-size: 11px; line-height: 1.15; padding: 0 2px; overflow: hidden; }
.preview-label tr.pl-title td { font-size: 14px; }
.preview-label tr.pl-name-row td { font-size: 10px; }
.preview-label .pl-name { word-break: break-all; }
.preview-label .pl-batch { text-align: left; font-size: 10px; }
.preview-label .pl-company { font-size: 10px; }
.preview-label .pl-center { text-align: center; }

.preset-dialog-body { display: flex; flex-direction: column; gap: 10px; }
.preset-search { width: 100%; }
.preset-list { display: flex; flex-direction: column; gap: 6px; max-height: 420px; overflow-y: auto; }
.preset-item { text-align: left; border: 1px solid var(--border); border-radius: 6px; background: transparent; padding: 8px 10px; cursor: pointer; }
.preset-item:hover { border-color: var(--primary); }
.preset-item-name { font-size: 13px; font-weight: 600; color: var(--text-primary); }
.preset-item-meta { font-size: 12px; color: var(--text-muted); margin-top: 2px; }
.preset-empty { color: var(--text-muted); font-size: 12px; padding: 12px 0; text-align: center; }
</style>
