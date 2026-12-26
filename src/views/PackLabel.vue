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
          <t-input v-model="companyName" style="width: 260px" placeholder="如 重庆超艺贸易有限公司" />
        </div>
        <div class="form-actions">
          <t-button @click="downloadPreviewImage" variant="outline" :loading="downloadingPreview">下载预览图</t-button>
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
            <t-button theme="danger" variant="text" size="small" @click="rows.splice(i, 1)">删除</t-button>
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
              <label class="field-label">打印张数</label>
              <t-input-number v-model="row.copies" :min="1" :max="999" theme="column" />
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
import { boxLabelPresetApi, packLabelFormApi, isTauriEnvironment } from '../api'
import { save } from '@tauri-apps/plugin-dialog'
import { writeFile } from '@tauri-apps/plugin-fs'
import { isUserCancellation } from '../utils/errorFeedback'
import {
  normalizePreset,
  SOURCE_BUILTIN,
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
const DEFAULT_COMPANY = '重庆超艺贸易有限公司'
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
const companyName = ref(DEFAULT_COMPANY)
const rows = reactive<PackLabelRow[]>([emptyRow()])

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
    companyName.value = data.companyName || DEFAULT_COMPANY
    if (data.rows.length) rows.splice(0, rows.length, ...data.rows)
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
  }, 300)
}

watch(
  () => [companyName.value, rows.map(r => ({ ...r }))],
  () => schedulePersist(),
  { deep: true },
)

const totalPrintQty = computed(() =>
  rows.reduce((n, r) => n + Math.max(1, Math.floor(Number(r.copies) || 1)), 0),
)

function addRow() {
  rows.push(emptyRow())
}

function resetForm() {
  // 清空 = 一行都不留（之前会留一个空行，看着像「多出来一行」）
  rows.splice(0, rows.length)
  companyName.value = DEFAULT_COMPANY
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
    .label tr.t-title { height: 15.5%; }
    .label tr.t-repo { height: 13.1%; }
    .label tr.t-name { height: 33.9%; }
    .label tr.t-qty { height: 13.1%; }
    .label tr.t-batch { height: 11.8%; }
    .label tr.t-company { height: 11.8%; }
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
            <tr class="t-repo"><td>品号:</td><td colspan="2">${escapeHtml(r.repo_no)}</td></tr>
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

// ====== 下载预览图：按打印版式把每页画成 PNG（纯 canvas，不改图片数据） ======
const downloadingPreview = ref(false)
/** 预览图精度：6 px/mm → A4 = 1260×1782 px */
const PREVIEW_PX_PER_MM = 6
/** 与打印 CSS 的 tr 高度一致（标题/品号/名称/数量/批号/公司） */
const LABEL_ROW_FRACTIONS = [0.155, 0.131, 0.339, 0.131, 0.118, 0.118]

function ptToPreviewPx(pt: number): number {
  return pt * 0.3528 * PREVIEW_PX_PER_MM
}

function wrapCanvasLines(ctx: CanvasRenderingContext2D, text: string, maxWidth: number): string[] {
  const lines: string[] = []
  let cur = ''
  for (const ch of text) {
    const next = cur + ch
    if (cur && ctx.measureText(next).width > maxWidth) {
      lines.push(cur)
      cur = ch
    } else {
      cur = next
    }
  }
  if (cur) lines.push(cur)
  return lines
}

function drawPackLabelCanvas(
  ctx: CanvasRenderingContext2D,
  x: number, y: number, w: number, h: number,
  row: PackLabelRow,
) {
  const S = PREVIEW_PX_PER_MM
  const colX = [0, w * 0.35, w * 0.64, w]
  const rowY = [0]
  for (const f of LABEL_ROW_FRACTIONS) rowY.push(rowY[rowY.length - 1] + f * h)
  rowY[rowY.length - 1] = h

  ctx.strokeStyle = '#000'
  ctx.fillStyle = '#000'
  ctx.lineWidth = Math.max(1, 0.18 * S)
  ctx.strokeRect(x, y, w, h)
  for (let i = 1; i < rowY.length - 1; i++) {
    ctx.beginPath(); ctx.moveTo(x, y + rowY[i]); ctx.lineTo(x + w, y + rowY[i]); ctx.stroke()
  }
  const vline = (idx: number, r: number) => {
    ctx.beginPath(); ctx.moveTo(x + colX[idx], y + rowY[r]); ctx.lineTo(x + colX[idx], y + rowY[r + 1]); ctx.stroke()
  }
  vline(1, 1); vline(1, 2); vline(1, 3); vline(2, 3)

  const cy = (r: number) => y + (rowY[r] + rowY[r + 1]) / 2
  ctx.textAlign = 'center'
  ctx.textBaseline = 'middle'

  ctx.font = `${ptToPreviewPx(12)}px SimSun, "宋体", serif`
  ctx.fillText('合格证', x + w / 2, cy(0))

  ctx.font = `${ptToPreviewPx(10)}px SimSun, "宋体", serif`
  ctx.fillText('品号:', x + colX[1] / 2, cy(1))
  ctx.fillText(row.repo_no, x + (colX[1] + w) / 2, cy(1))

  ctx.fillText('名称:', x + colX[1] / 2, cy(2))
  ctx.font = `${ptToPreviewPx(9)}px SimSun, "宋体", serif`
  const nameLines = wrapCanvasLines(ctx, row.name, w - colX[1] - 2 * S)
  const lineH = ptToPreviewPx(9) * 1.15
  let ty = cy(2) - (nameLines.length - 1) * lineH / 2
  for (const line of nameLines) { ctx.fillText(line, x + (colX[1] + w) / 2, ty); ty += lineH }

  ctx.font = `${ptToPreviewPx(10)}px SimSun, "宋体", serif`
  ctx.fillText('数量:', x + colX[1] / 2, cy(3))
  ctx.fillText(String(row.qty), x + (colX[1] + colX[2]) / 2, cy(3))
  ctx.fillText('PCS', x + (colX[2] + w) / 2, cy(3))

  ctx.font = `${ptToPreviewPx(9)}px SimSun, "宋体", serif`
  ctx.textAlign = 'left'
  ctx.fillText(`批号：   ${row.batch_no}`, x + 1.2 * S, cy(4))

  ctx.textAlign = 'center'
  ctx.fillText(companyName.value, x + w / 2, cy(5))
}

function renderPackLabelPageCanvas(chunk: PackLabelRow[]): HTMLCanvasElement {
  const S = PREVIEW_PX_PER_MM
  const pageW = 210 * S
  const pageH = 297 * S
  const pad = 5 * S
  const gap = 4 * S
  const colW = (pageW - pad * 2 - gap * 3) / 4
  const rowH = (pageH - pad * 2 - gap * 6) / 7
  const canvas = document.createElement('canvas')
  canvas.width = pageW
  canvas.height = pageH
  const ctx = canvas.getContext('2d')!
  ctx.fillStyle = '#fff'
  ctx.fillRect(0, 0, pageW, pageH)
  chunk.forEach((row, i) => {
    const col = i % 4
    const r = Math.floor(i / 4)
    drawPackLabelCanvas(ctx, pad + col * (colW + gap), pad + r * (rowH + gap), colW, rowH, row)
  })
  return canvas
}

function previewFileStamp(): string {
  const d = new Date()
  const p = (n: number) => String(n).padStart(2, '0')
  return `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}`
}

async function downloadPreviewImage() {
  if (!rows.length) { MessagePlugin.warning('暂无预览'); return }
  const expanded: PackLabelRow[] = []
  for (const r of rows) {
    const n = Math.max(1, Math.floor(Number(r.copies) || 1))
    for (let i = 0; i < n; i++) expanded.push(r)
  }
  const chunks: PackLabelRow[][] = []
  for (let i = 0; i < expanded.length; i += PER_PAGE) chunks.push(expanded.slice(i, i + PER_PAGE))
  downloadingPreview.value = true
  try {
    const stamp = previewFileStamp()
    const files: { name: string; bytes: Uint8Array }[] = []
    for (let i = 0; i < chunks.length; i++) {
      const canvas = renderPackLabelPageCanvas(chunks[i])
      const blob = await new Promise<Blob | null>(resolve => canvas.toBlob(resolve, 'image/png'))
      if (!blob) throw new Error('生成预览图失败')
      const suffix = chunks.length > 1 ? `-第${i + 1}页` : ''
      files.push({ name: `包装标签-${stamp}${suffix}.png`, bytes: new Uint8Array(await blob.arrayBuffer()) })
    }
    if (isTauriEnvironment()) {
      const filePath = await save({ defaultPath: files[0].name, filters: [{ name: 'PNG 图片', extensions: ['png'] }] })
      if (!filePath) return
      const base = filePath.replace(/\.png$/i, '')
      for (let i = 0; i < files.length; i++) {
        await writeFile(i === 0 ? filePath : `${base}-第${i + 1}页.png`, files[i].bytes)
      }
      MessagePlugin.success(`预览图已保存（${files.length} 页）`)
    } else {
      for (const f of files) {
        const url = URL.createObjectURL(new Blob([f.bytes as unknown as BlobPart], { type: 'image/png' }))
        const a = document.createElement('a')
        a.href = url
        a.download = f.name
        a.click()
        setTimeout(() => URL.revokeObjectURL(url), 1000)
      }
    }
  } catch (error) {
    if (isUserCancellation(error)) return
    MessagePlugin.error('下载预览图失败：' + (error instanceof Error ? error.message : String(error)))
  } finally {
    downloadingPreview.value = false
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
