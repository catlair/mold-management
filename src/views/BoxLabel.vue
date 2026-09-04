<template>
  <div class="box-label-page">
    <header class="page-header">
      <h1>包装箱标识</h1>
      <p class="muted">录入标签数据 → 打印 A4（每页 10 个标签 5×2，含二维码）</p>
    </header>

    <section class="global-config">
      <div class="config-form">
        <div class="config-item">
          <label class="field-label">公司代码</label>
          <t-input v-model="companyCode" style="width: 140px" placeholder="如 02001" />
        </div>
        <div class="config-item">
          <label class="field-label">公司名</label>
          <t-input v-model="companyName" style="width: 220px" placeholder="如 重庆超艺贸易有限公司" />
        </div>
        <div class="form-actions">
          <t-button @click="handlePrint" theme="primary" :loading="printing">打印</t-button>
          <t-button @click="resetForm" variant="outline">清空</t-button>
        </div>
      </div>
    </section>

    <section class="rows-editor">
      <div class="editor-toolbar">
        <span class="editor-title">标签数据</span>
        <div class="toolbar-actions">
          <t-button @click="openPresetDialog(-1)" theme="success" variant="outline" size="small">
            <template #icon><t-icon name="folder-open" /></template>
            从模板新增
          </t-button>
          <t-button @click="addRow" theme="primary" variant="outline" size="small">
            <template #icon><t-icon name="add" /></template>
            新增标签
          </t-button>
        </div>
      </div>

      <!-- 常用产品一键填充：点击直接新建一张已填好的标签卡 -->
      <div v-if="presets.length" class="quick-presets">
        <span class="quick-label">快速填充</span>
        <button
          v-for="(p, i) in presets"
          :key="i"
          type="button"
          class="quick-chip"
          :title="p.repo_no ? `品号 ${p.repo_no}` : ''"
          @click="applyPreset(p)"
        >
          <t-icon name="folder-open" />
          {{ p.name_spec }}
        </button>
      </div>

      <div v-for="(row, rIndex) in rows" :key="rIndex" class="label-card">
        <div class="card-head">
          <span class="card-index">标签 {{ rIndex + 1 }}</span>
          <div class="card-actions">
            <t-button @click="openPresetDialog(rIndex)" theme="primary" variant="outline" size="small">
              <template #icon><t-icon name="folder-open" /></template>
              从模板填充
            </t-button>
            <t-button @click="removeRow(rIndex)" theme="danger" variant="outline" size="small" :disabled="rows.length <= 1">
              <template #icon><t-icon name="delete" /></template>
              删除
            </t-button>
          </div>
        </div>
        <div class="card-body">
          <div class="field-row field-row-full">
            <label class="field-label">名称及规格</label>
            <t-input v-model="row.name_spec" placeholder="如 十字槽自攻螺钉Screw st4.2X13(白色)" size="small" :status="row.name_spec ? undefined : 'error'" />
          </div>
          <div class="field-row">
            <label class="field-label">品号</label>
            <t-input v-model="row.repo_no" placeholder="如 CHCQP00264" size="small" :status="row.repo_no ? undefined : 'error'" />
          </div>
          <div class="field-row">
            <label class="field-label">生产批号</label>
            <t-input v-model="row.batch_no" placeholder="如 20260702" size="small" :status="row.batch_no ? undefined : 'error'" />
          </div>
          <div class="field-row">
            <label class="field-label">最小包装数量</label>
            <div class="input-with-unit">
              <t-input-number v-model="row.min_pack_qty" :min="0" :step="100" size="small" :theme="'column'" class="num-input" />
              <span class="unit">PCS</span>
            </div>
          </div>
          <div class="field-row">
            <label class="field-label">内包装数量</label>
            <div class="input-with-unit">
              <t-input-number v-model="row.inner_pack_qty" :min="0" :step="1" size="small" :theme="'column'" class="num-input" />
              <t-input v-model="row.inner_pack_unit" placeholder="袋" size="small" style="width: 56px" />
            </div>
          </div>
          <div class="field-row">
            <label class="field-label">包装数量</label>
            <div class="input-with-unit">
              <t-input-number v-model="row.pack_qty" :min="0" :step="500" size="small" :theme="'column'" class="num-input" :status="row.pack_qty > 0 ? undefined : 'error'" />
              <span class="unit">PCS</span>
            </div>
          </div>
          <div class="field-row">
            <label class="field-label">打印数量</label>
            <t-input-number v-model="row.qty" :min="1" :max="999" size="small" :theme="'column'" class="num-input" />
          </div>
        </div>
      </div>
    </section>

    <!-- 产品模板选择对话框 -->
    <t-dialog attach="body"
      v-model:visible="presetDialogVisible"
      :header="presetTargetIndex === -1 ? '从模板新增标签' : `为「标签 ${presetTargetIndex + 1}」填充模板`"
      width="min(92vw, 560px)"
    >
      <div class="preset-dialog-body">
        <t-input
          v-model="presetKeyword"
          placeholder="输入产品名称 / 品号 / 规格关键字搜索"
          clearable
          size="large"
          class="preset-search"
        >
          <template #prefix-icon><t-icon name="search" /></template>
        </t-input>
        <div class="preset-list">
          <div
            v-for="(p, i) in filteredPresets"
            :key="i"
            class="preset-item"
            @click="confirmPreset(i)"
          >
            <div class="preset-item-name">{{ p.name_spec }}</div>
            <div class="preset-item-meta">
              <span v-if="p.repo_no" class="tag">品号 {{ p.repo_no }}</span>
              <span v-if="p.batch_no" class="tag">批号 {{ p.batch_no }}</span>
              <span v-if="p.min_pack_qty" class="tag">数量 {{ p.min_pack_qty }}</span>
              <span class="tag src">{{ p.source }}</span>
            </div>
          </div>
          <div v-if="filteredPresets.length === 0" class="preset-empty">未找到匹配的产品模板</div>
        </div>
      </div>
      <template #footer>
        <t-button @click="presetDialogVisible = false">取消</t-button>
      </template>
    </t-dialog>

    <!-- 打印预览区（A4 每页 10 标签 5×2） -->
    <section class="print-preview">
      <h2 class="preview-title">打印预览</h2>
      <div class="preview-pages">
        <div v-for="(page, pageIndex) in printGroups" :key="pageIndex" class="preview-page">
          <template v-for="row in 5" :key="row">
            <div v-if="slotIndex(row * 2 - 2)! < page.length" class="preview-label">
              <img class="p-qr-img" :src="qrOf(page[slotIndex(row * 2 - 2)!]!)" alt="二维码" />
              <table>
                <tbody>
                <tr>
                  <td class="p-a">名称及规格</td>
                  <td class="p-bc p-name" colspan="2">{{ page[slotIndex(row * 2 - 2)!]!.name_spec }}</td>
                  <td class="p-qr" rowspan="5"></td>
                </tr>
                <tr><td class="p-a">品　号</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 2)!]!.repo_no }}</td></tr>
                <tr><td class="p-a">生产批号</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 2)!]!.batch_no }}</td></tr>
                <tr><td class="p-a">最小包装数量</td><td class="p-bc" colspan="2">{{ fmtQty(page[slotIndex(row * 2 - 2)!]!.min_pack_qty) }}</td></tr>
                <tr><td class="p-a">内包装数量</td><td class="p-bc" colspan="2">{{ fmtInner(page[slotIndex(row * 2 - 2)!]!) }}</td></tr>
                <tr><td class="p-a">包装数量</td><td class="p-pack" colspan="3">{{ fmtQty(page[slotIndex(row * 2 - 2)!]!.pack_qty) }}</td></tr>
                <tr><td class="p-company" colspan="4">{{ companyName }}</td></tr>
                </tbody>
              </table>
            </div>
            <div v-else class="preview-label empty"></div>
            <div v-if="slotIndex(row * 2 - 1)! < page.length" class="preview-label">
              <img class="p-qr-img" :src="qrOf(page[slotIndex(row * 2 - 1)!]!)" alt="二维码" />
              <table>
                <tbody>
                <tr>
                  <td class="p-a">名称及规格</td>
                  <td class="p-bc p-name" colspan="2">{{ page[slotIndex(row * 2 - 1)!]!.name_spec }}</td>
                  <td class="p-qr" rowspan="5"></td>
                </tr>
                <tr><td class="p-a">品　号</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 1)!]!.repo_no }}</td></tr>
                <tr><td class="p-a">生产批号</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 1)!]!.batch_no }}</td></tr>
                <tr><td class="p-a">最小包装数量</td><td class="p-bc" colspan="2">{{ fmtQty(page[slotIndex(row * 2 - 1)!]!.min_pack_qty) }}</td></tr>
                <tr><td class="p-a">内包装数量</td><td class="p-bc" colspan="2">{{ fmtInner(page[slotIndex(row * 2 - 1)!]!) }}</td></tr>
                <tr><td class="p-a">包装数量</td><td class="p-pack" colspan="3">{{ fmtQty(page[slotIndex(row * 2 - 1)!]!.pack_qty) }}</td></tr>
                <tr><td class="p-company" colspan="4">{{ companyName }}</td></tr>
                </tbody>
              </table>
            </div>
            <div v-else class="preview-label empty"></div>
          </template>
        </div>
      </div>
    </section>
  </div>
</template>

<script setup lang="ts">
import { computed, reactive, ref, shallowRef, watch } from 'vue'
import { MessagePlugin } from 'tdesign-vue-next'
import QRCode from 'qrcode'
import presetsData from './box_label_presets.json'

interface Preset {
  source: string
  type: string
  name_spec: string
  repo_no: string
  batch_no: string
  min_pack_qty: string
  inner_pack_qty: string
  pack_qty: string
  company: string
}

const presets = presetsData as Preset[]

function parseQty(v: string): number {
  if (!v) return 0
  const m = v.replace(/,/g, '').match(/[\d\.]+/)
  return m ? Math.round(parseFloat(m[0])) : 0
}

function parseInner(v: string): { qty: number; unit: string } {
  if (!v) return { qty: 0, unit: '袋' }
  const m = v.match(/[\d\.]+/)
  const qty = m ? Math.round(parseFloat(m[0])) : 0
  const unitM = v.match(/[（(]([^）)]+)[)）]/)
  const unit = unitM ? unitM[1] : '袋'
  return { qty, unit }
}

interface BoxLabelRow {
  name_spec: string
  repo_no: string
  batch_no: string
  min_pack_qty: number
  inner_pack_qty: number
  inner_pack_unit: string
  pack_qty: number
  qty: number
}

const STORAGE_KEY = 'box-label-form-v2'

interface PersistedState {
  companyCode: string
  companyName: string
  rows: BoxLabelRow[]
}

function loadPersisted(): PersistedState | null {
  try {
    const raw = localStorage.getItem(STORAGE_KEY)
    if (!raw) return null
    const data = JSON.parse(raw)
    if (!data || !Array.isArray(data.rows)) return null
    return data as PersistedState
  } catch {
    return null
  }
}

const persisted = loadPersisted()
const companyCode = ref(persisted?.companyCode ?? '02001')
const companyName = ref(persisted?.companyName ?? '重庆超艺贸易有限公司')

function blankRow(): BoxLabelRow {
  return {
    name_spec: '',
    repo_no: '',
    batch_no: '',
    min_pack_qty: 2500,
    inner_pack_qty: 4,
    inner_pack_unit: '袋',
    pack_qty: 10000,
    qty: 1,
  }
}

const rows = reactive<BoxLabelRow[]>(
  persisted?.rows && persisted.rows.length > 0
    ? persisted.rows.map(r => ({ ...blankRow(), ...r, qty: r.qty ?? 1 }))
    : [blankRow()]
)

function addRow() {
  rows.push(blankRow())
}
function removeRow(index: number) {
  if (rows.length <= 1) {
    MessagePlugin.warning('至少保留一行')
    return
  }
  rows.splice(index, 1)
}
function resetForm() {
  rows.splice(0, rows.length, blankRow())
  companyCode.value = '02001'
  companyName.value = '重庆超艺贸易有限公司'
  MessagePlugin.success('已清空')
}

const presetDialogVisible = ref(false)
const presetTargetIndex = ref(-1)
const presetKeyword = ref('')

const filteredPresets = computed(() => {
  const kw = presetKeyword.value.trim().toLowerCase()
  if (!kw) return presets
  return presets.filter(p => {
    return [p.name_spec, p.repo_no, p.batch_no, p.source].some(v => v && v.toLowerCase().includes(kw))
  })
})

function fillRowFromPreset(row: BoxLabelRow, preset: Preset) {
  row.name_spec = preset.name_spec || row.name_spec
  row.repo_no = preset.repo_no || row.repo_no
  row.batch_no = preset.batch_no || row.batch_no
  if (preset.min_pack_qty) row.min_pack_qty = parseQty(preset.min_pack_qty)
  const inner = parseInner(preset.inner_pack_qty || preset.min_pack_qty)
  row.inner_pack_qty = inner.qty
  row.inner_pack_unit = inner.unit
  if (preset.pack_qty) row.pack_qty = parseQty(preset.pack_qty)
  else row.pack_qty = row.min_pack_qty
  if (preset.company) companyName.value = preset.company
}

// 快捷条一键填充：新建一张卡并套用模板（模板已精简，通常只有一个产品）
function applyPreset(preset: Preset) {
  const row = blankRow()
  fillRowFromPreset(row, preset)
  rows.push(row)
  MessagePlugin.success(`已填充：${preset.name_spec}`)
}

// 数量显示：0/空不打印「0PCS」这类无意义值，留空更符合实际标签
function fmtQty(v: number): string {
  return v > 0 ? `${v}PCS` : ''
}
function fmtInner(r: BoxLabelRow): string {
  return r.inner_pack_qty > 0 ? `${r.inner_pack_qty}（${r.inner_pack_unit || '袋'}）` : ''
}

// 打开模板选择对话框。targetIndex=-1 表示新增一张卡；>=0 表示填充指定卡片
function openPresetDialog(targetIndex: number) {
  presetTargetIndex.value = targetIndex
  presetKeyword.value = ''
  presetDialogVisible.value = true
}

// 点击列表项确认填充
function confirmPreset(presetIndex: number) {
  const preset = filteredPresets.value[presetIndex]
  if (!preset) return
  let targetRow: BoxLabelRow
  if (presetTargetIndex.value === -1) {
    targetRow = blankRow()
    rows.push(targetRow)
  } else {
    targetRow = rows[presetTargetIndex.value]
  }
  fillRowFromPreset(targetRow, preset)
  presetDialogVisible.value = false
  MessagePlugin.success(`已填充：${preset.name_spec}`)
}

function compactBatch(no: string): string {
  return String(no ?? '').trim().replace(/[-/]/g, '')
}

function qrContent(r: BoxLabelRow): string {
  return `${String(companyCode.value ?? '').trim()}-${String(r.repo_no ?? '').trim()}-${compactBatch(r.batch_no)}-${r.pack_qty ?? ''}`
}

const qrMap = shallowRef(new Map<BoxLabelRow, string>())
function setQr(row: BoxLabelRow, url: string) {
  if (qrMap.value.get(row) === url) return
  const m = new Map(qrMap.value)
  m.set(row, url)
  qrMap.value = m
}
function qrOf(row: BoxLabelRow): string | undefined {
  return qrMap.value.get(row)
}

async function generateQr(row: BoxLabelRow) {
  if (qrOf(row)) return
  try {
    const url = await QRCode.toDataURL(qrContent(row), {
      width: 300,
      margin: 1,
      errorCorrectionLevel: 'M',
    })
    setQr(row, url)
  } catch {
    /* skip */
  }
}

// 注意：此 watch 必须在 qrContent / generateQr / qrMap 全部定义之后声明，
// 因为 { immediate: true } 会在 setup 同步阶段立即执行，若 qrMap 尚未初始化
// 会触发 TDZ（ReferenceError: Cannot access 'qrMap' before initialization），
// 导致 BoxLabel 组件挂载失败、整个应用布局被破坏。
let saveTimer: ReturnType<typeof setTimeout> | null = null
watch(
  () => rows.map(r => qrContent(r)),
  () => {
    if (saveTimer) clearTimeout(saveTimer)
    saveTimer = setTimeout(() => {
      try {
        localStorage.setItem(
          STORAGE_KEY,
          JSON.stringify({
            companyCode: companyCode.value,
            companyName: companyName.value,
            rows: rows.map(r => ({ ...r })),
          })
        )
      } catch {
        /* ignore quota */
      }
    }, 300)
    for (let i = 0; i < rows.length; i++) {
      void generateQr(rows[i])
    }
  },
  { immediate: true }
)

const printGroups = computed(() => {
  // 按每行 qty 数量展开
  const expanded: BoxLabelRow[] = []
  for (const r of rows) {
    const n = Math.max(1, Math.floor(r.qty) || 1)
    for (let i = 0; i < n; i++) expanded.push(r)
  }
  const groups: BoxLabelRow[][] = []
  for (let i = 0; i < expanded.length; i += 10) {
    groups.push(expanded.slice(i, i + 10))
  }
  return groups
})

// 列优先填充：5×2 网格中槽位 → 标签索引
// 槽位 0,2,4,6,8 = 左列 5 格 → 标签 0..4
// 槽位 1,3,5,7,9 = 右列 5 格 → 标签 5..9
function slotIndex(k: number): number {
  if (k % 2 === 0) return k / 2
  return 5 + (k - 1) / 2
}

const printing = ref(false)

async function handlePrint() {
  if (rows.length === 0) {
    MessagePlugin.warning('请添加标签数据')
    return
  }
  const invalid = rows.findIndex(r => !r.name_spec || !r.repo_no || !r.batch_no || !r.pack_qty)
  if (invalid >= 0) {
    MessagePlugin.warning(`第 ${invalid + 1} 行：名称/品号/批号/包装数量不能为空`)
    return
  }
  printing.value = true
  try {
    await Promise.all(rows.map(row => generateQr(row)))
    await new Promise(resolve => setTimeout(resolve, 100))

    const iframe = document.createElement('iframe')
    iframe.style.position = 'fixed'
    iframe.style.right = '0'
    iframe.style.bottom = '0'
    iframe.style.width = '0'
    iframe.style.height = '0'
    iframe.style.border = '0'
    document.body.appendChild(iframe)
    const doc = iframe.contentWindow!.document
    doc.write(buildPrintHtml())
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

function escapeHtml(s: string): string {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
}

function buildPrintHtml(): string {
  const css = `
    * { box-sizing: border-box; margin: 0; padding: 0; }
    @page { size: A4 portrait; margin: 4mm; }
    body { font-family: '微软雅黑', 'SimSun', sans-serif; color: #000; background: #fff; }
    .page {
      width: 210mm; height: 297mm;
      padding: 0;
      display: grid;
      grid-template-columns: 1fr 1fr;
      grid-template-rows: repeat(5, 1fr);
      gap: 8mm;
      page-break-after: always;
    }
    .page:last-child { page-break-after: auto; }
    .label {
      position: relative;
      border: 0.6pt solid #000;
      background: #fff;
      overflow: hidden;
    }
    .label.empty {
      border: none;
      background: transparent;
    }
    .label table {
      width: 100%; height: 100%;
      border-collapse: collapse; table-layout: fixed;
    }
    .label td {
      border: 0.6pt solid #000;
      padding: 0.8mm 1.2mm;
      vertical-align: middle;
      font-size: 9pt;
      overflow: hidden;
      height: 6mm;
    }
    .label td.a { width: 22%; font-size: 8.5pt; white-space: nowrap; text-align: left; }
    .label td.bc { text-align: center; }
    .label td.qr-cell { width: 45%; padding: 1mm; vertical-align: middle; text-align: center; position: relative; }
    .label td.pack { text-align: center; font-size: 10pt; }
    .label td.company { text-align: center; font-size: 9.5pt; height: 6mm; white-space: nowrap; }
    .label td.name-val { font-size: 8.5pt; text-align: center; word-break: break-all; }
    .label .qr-img {
      position: absolute;
      top: 1mm; right: 1mm;
      width: calc(45% - 2mm);
      height: calc(5 / 7 * 100% - 2mm);
      object-fit: contain;
    }
  `
  // 按每行 qty 数量展开
  const expanded: BoxLabelRow[] = []
  for (const r of rows) {
    const n = Math.max(1, Math.floor(r.qty) || 1)
    for (let i = 0; i < n; i++) expanded.push(r)
  }

  const pages: string[] = []
  for (let i = 0; i < expanded.length; i += 10) {
    const page = expanded.slice(i, i + 10)

    const cells: string[] = []
    // 列优先填充：左列槽位 0,2,4,6,8 → 标签 0..4；右列槽位 1,3,5,7,9 → 标签 5..9
    for (let row = 0; row < 5; row++) {
      for (let col = 0; col < 2; col++) {
        const k = row * 2 + col
        const idx = slotIndex(k)
        const r = idx < page.length ? page[idx] : null
        const qr = r ? (qrOf(r) || '') : ''
        if (r) {
          cells.push(`
          <div class="label">
            <img class="qr-img" src="${qr}" alt="" />
            <table>
              <tbody>
              <tr>
                <td class="a">名称及规格</td>
                <td class="bc name-val" colspan="2">${escapeHtml(r.name_spec)}</td>
                <td class="qr-cell" rowspan="5"></td>
              </tr>
              <tr><td class="a">品　号</td><td class="bc" colspan="2">${escapeHtml(r.repo_no)}</td></tr>
              <tr><td class="a">生产批号</td><td class="bc" colspan="2">${escapeHtml(r.batch_no)}</td></tr>
              <tr><td class="a">最小包装数量</td><td class="bc" colspan="2">${fmtQty(r.min_pack_qty)}</td></tr>
              <tr><td class="a">内包装数量</td><td class="bc" colspan="2">${fmtInner(r)}</td></tr>
              <tr><td class="a">包装数量</td><td class="pack" colspan="3">${fmtQty(r.pack_qty)}</td></tr>
              <tr><td class="company" colspan="4">${escapeHtml(companyName.value)}</td></tr>
              </tbody>
            </table>
          </div>`)
        } else {
          // 空槽位（用不可见但占位）—— 不画标签框，避免视觉污染
          cells.push(`<div class="label empty"></div>`)
        }
      }
    }
    pages.push(`<div class="page">${cells.join('')}</div>`)
  }
  return `<html><head><meta charset="utf-8"><style>${css}</style></head><body>${pages.join('')}</body></html>`
}
</script>

<style>
.box-label-page {
  padding: 20px 24px;
  display: flex;
  flex-direction: column;
  gap: 18px;
  height: 100%;
  min-height: 0;
  overflow-y: auto;
  overflow-x: hidden;
}
.page-header h1 { margin: 0 0 6px; font-size: 22px; }
.page-header .muted { margin: 0; color: var(--text-muted); font-size: 13px; }
.config-form { background: var(--surface-muted); padding: 12px 16px; border-radius: 8px; display: flex; align-items: flex-end; gap: 16px; flex-wrap: wrap; }
.config-item { display: flex; flex-direction: column; gap: 4px; }
.config-item .field-label { font-size: 12px; color: var(--text-muted); }
.rows-editor { display: flex; flex-direction: column; gap: 12px; }
.editor-toolbar { display: flex; align-items: center; justify-content: space-between; }
.toolbar-actions { display: flex; gap: 8px; }
.editor-title { font-size: 15px; font-weight: 600; color: var(--text-primary); }
.quick-presets { display: flex; align-items: center; flex-wrap: wrap; gap: 8px; }
.quick-label { font-size: 12px; color: var(--text-muted); }
.quick-chip { display: inline-flex; align-items: center; gap: 5px; padding: 4px 12px; border: 1px solid var(--border); border-radius: 999px; background: var(--card-bg); color: var(--text-primary); font-size: 12px; cursor: pointer; transition: 160ms ease; }
.quick-chip:hover { border-color: var(--primary); color: var(--primary); background: var(--surface-hover); }
.quick-chip .t-icon { font-size: 13px; }
.label-card { background: var(--card-bg); border: 1px solid var(--border); border-radius: 10px; padding: 12px 16px; }
.card-head { display: flex; align-items: center; justify-content: space-between; margin-bottom: 12px; }
.card-actions { display: flex; gap: 8px; }
.card-index { font-size: 13px; font-weight: 600; color: var(--text-primary); }
.card-body { display: grid; grid-template-columns: 1fr 1fr; gap: 12px 20px; }
.field-row { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.field-row-full { grid-column: 1 / -1; }
.field-label { font-size: 12px; color: var(--text-muted); }
.input-with-unit { display: flex; align-items: center; gap: 6px; }
.num-input { width: 100%; flex: 1; }
.unit { color: var(--text-muted); font-size: 12px; white-space: nowrap; }
.preview-title { font-size: 16px; margin: 0 0 10px; color: var(--text-primary); }
.print-preview { background: var(--card-bg); padding: 16px; border-radius: 8px; }
.preview-pages { display: flex; flex-direction: column; gap: 16px; }
.preview-page {
  display: grid;
  grid-template-columns: 1fr 1fr;
  grid-template-rows: repeat(5, 1fr);
  gap: 12px;
  padding: 6px;
  min-height: 900px;
}

.preview-label { position: relative; border: 1px solid #a6a6a6; border-radius: 2px; background: #fff; color: #000; overflow: hidden; }
.preview-label.empty { border-color: transparent; }
.preview-label table { width: 100%; height: 100%; border-collapse: collapse; table-layout: fixed; }
.preview-label td { border: 1px solid #a6a6a6; padding: 2px 4px; vertical-align: middle; font-size: 10px; height: 23px; }
.preview-label .p-a { width: 22%; text-align: left; white-space: nowrap; font-size: 10px; }
.preview-label .p-bc { text-align: center; word-break: break-all; }
.preview-label .p-name { font-size: 9px; }
.preview-label .p-qr { width: 45%; padding: 2px; vertical-align: middle; text-align: center; height: auto; position: relative; }
.preview-label .p-qr-img {
  position: absolute;
  top: 2px; right: 2px;
  width: calc(45% - 4px);
  height: calc(5 / 7 * 100% - 4px);
  object-fit: contain;
}
.preview-label .p-pack { text-align: center; font-size: 10px; }
.preview-label .p-company { text-align: center; font-size: 10px; height: 28px; white-space: nowrap; }

/* 产品模板选择对话框 */
.preset-dialog-body { display: flex; flex-direction: column; gap: 12px; max-height: 480px; }
.preset-list { flex: 1; overflow-y: auto; border: 1px solid var(--border); border-radius: 8px; }
.preset-item {
  padding: 10px 14px;
  border-bottom: 1px solid var(--border);
  cursor: pointer;
  transition: background 0.15s;
}
.preset-item:last-child { border-bottom: none; }
.preset-item:hover { background: var(--primary-bg, rgba(64, 158, 255, 0.08)); }
.preset-item-name { font-size: 13px; font-weight: 600; color: var(--text-primary); margin-bottom: 4px; }
.preset-item-meta { display: flex; flex-wrap: wrap; gap: 6px; }
.preset-item-meta .tag {
  font-size: 11px;
  color: var(--text-muted);
  background: rgba(128, 128, 128, 0.1);
  padding: 1px 7px;
  border-radius: 4px;
}
.preset-item-meta .tag.src { color: rgba(64, 158, 255, 0.9); }
.preset-empty { padding: 24px; text-align: center; color: var(--text-muted); font-size: 13px; }
</style>
