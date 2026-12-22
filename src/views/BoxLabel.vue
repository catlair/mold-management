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

      <div v-if="rows.length === 0" class="rows-empty">暂无标签，点击「新增标签」或「从模板新增」</div>
      <div v-for="(row, rIndex) in rows" :key="rIndex" class="label-card">
        <div class="card-head">
          <span class="card-index">标签 {{ rIndex + 1 }}</span>
          <div class="card-actions">
            <t-button @click="openPresetDialog(rIndex)" theme="primary" variant="outline" size="small">
              <template #icon><t-icon name="folder-open" /></template>
              从模板填充
            </t-button>
            <t-button @click="saveRowAsPreset(row)" theme="warning" variant="outline" size="small" :loading="savingPreset">
              <template #icon><t-icon name="save" /></template>
              存为模板
            </t-button>
            <t-button @click="removeRow(rIndex)" theme="danger" variant="outline" size="small">
              <template #icon><t-icon name="delete" /></template>
              删除
            </t-button>
          </div>
        </div>
        <div class="card-body">
          <div class="field-row field-row-full">
            <label class="field-label">名称及规格</label>
            <t-input v-model="row.name_spec" placeholder="十字槽自攻螺钉Screw st4.2X13(白色)" size="large" />
          </div>
          <div class="field-row">
            <label class="field-label">品号</label>
            <t-input v-model="row.repo_no" placeholder="CHCQP00264" size="large" />
          </div>
          <div class="field-row">
            <label class="field-label">QAD 编码</label>
            <t-input v-model="row.qad_code" placeholder="711179" size="large" />
          </div>
          <div class="field-row">
            <label class="field-label">生产批号</label>
            <t-input v-model="row.batch_no" placeholder="20260702" size="large" />
          </div>
          <div class="field-row">
            <label class="field-label">送货时间</label>
            <t-date-picker v-model="row.delivery_date" value-type="YYYY-MM-DD" size="large" class="date-input" />
          </div>
          <div class="field-row">
            <label class="field-label">最小包装数量</label>
            <div class="input-with-unit">
              <t-input-number v-model="row.min_pack_qty" :min="0" :step="100" size="large" :theme="'column'" class="num-input" />
              <span class="unit">PCS</span>
            </div>
          </div>
          <div class="field-row">
            <label class="field-label">内包装数量</label>
            <div class="input-with-unit">
              <t-input-number v-model="row.inner_pack_qty" :min="0" :step="1" size="large" :theme="'column'" class="num-input" />
              <t-input v-model="row.inner_pack_unit" placeholder="袋" size="large" style="width: 64px" />
            </div>
          </div>
          <div class="field-row">
            <label class="field-label">包装数量</label>
            <div class="input-with-unit">
              <t-input-number v-model="row.pack_qty" :min="0" :step="500" size="large" :theme="'column'" class="num-input" />
              <span class="unit">PCS</span>
            </div>
            <p v-if="expectedPackQty(row) > 0" class="qty-formula" :class="{ warn: !isPackQtyAuto(row) }">
              <template v-if="isPackQtyAuto(row)">
                {{ row.inner_pack_qty }}{{ row.inner_pack_unit || '袋' }} × {{ row.min_pack_qty }} = {{ expectedPackQty(row) }} PCS（自动）
              </template>
              <template v-else>
                与构成不符：{{ row.inner_pack_qty }}{{ row.inner_pack_unit || '袋' }} × {{ row.min_pack_qty }} = {{ expectedPackQty(row) }} PCS
                <span class="qty-fix" role="button" tabindex="0" @click="applyExpectedPackQty(row)">按构成修正</span>
              </template>
            </p>
          </div>
          <div class="field-row">
            <label class="field-label">打印数量</label>
            <t-input-number v-model="row.qty" :min="1" :max="999" size="large" :theme="'column'" class="num-input" />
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
        <div class="preset-hint">模板保存在本机数据库（随数据文件、备份与完整数据包一起迁移）。</div>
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
            :key="p.repo_no || `preset-${i}`"
            class="preset-item"
            @click="confirmPreset(i)"
          >
            <div class="preset-item-main">
              <div class="preset-item-name">{{ p.name_spec }}</div>
              <div class="preset-item-meta">
                <span v-if="p.repo_no" class="tag">品号 {{ p.repo_no }}</span>
                <span v-if="p.qad_code" class="tag">QAD {{ p.qad_code }}</span>
                <span v-if="p.batch_no" class="tag">批号 {{ p.batch_no }}</span>
                <span v-if="p.min_pack_qty" class="tag">数量 {{ p.min_pack_qty }}</span>
                <span class="tag src">{{ p.source }}</span>
              </div>
            </div>
            <t-tooltip content="删除该模板（仅本机）">
              <t-button
                class="preset-del"
                theme="danger"
                variant="text"
                size="small"
                @click.stop="deletePreset(p)"
              >
                <template #icon><t-icon name="delete" /></template>
              </t-button>
            </t-tooltip>
          </div>
          <div v-if="filteredPresets.length === 0" class="preset-empty">未找到匹配的产品模板</div>
        </div>
      </div>
      <template #footer>
        <t-button @click="presetDialogVisible = false">关闭</t-button>
      </template>
    </t-dialog>

    <!-- 打印预览区（A4 每页 10 标签 5×2） -->
    <section class="print-preview">
      <h2 class="preview-title">打印预览</h2>
      <div class="preview-pages">
        <div v-for="(page, pageIndex) in printGroups" :key="pageIndex" class="preview-page">
          <template v-for="row in 5" :key="row">
            <div v-if="slotIndex(row * 2 - 2)! < page.length" class="preview-label">
              <table>
                <tbody>
                <tr>
                  <td class="p-a">名称及规格</td>
                  <td class="p-bc p-name" colspan="2">{{ page[slotIndex(row * 2 - 2)!]!.name_spec }}</td>
                  <td class="p-qr" rowspan="5"><img class="p-qr-img" :src="qrOf(page[slotIndex(row * 2 - 2)!]!)" alt="二维码" /></td>
                </tr>
                <tr><td class="p-a">品　号</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 2)!]!.repo_no }}</td></tr>
                <tr><td class="p-a">生产批号</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 2)!]!.batch_no }}</td></tr>
                <tr><td class="p-a">最小包装数量</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 2)!]!.min_pack_qty }}PCS</td></tr>
                <tr><td class="p-a">内包装数量</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 2)!]!.inner_pack_qty }}（{{ page[slotIndex(row * 2 - 2)!]!.inner_pack_unit || '袋' }}）</td></tr>
                <tr><td class="p-a">包装数量</td><td class="p-pack" colspan="3">{{ page[slotIndex(row * 2 - 2)!]!.pack_qty }}PCS</td></tr>
                <tr><td class="p-company" colspan="4">{{ companyName }}</td></tr>
                </tbody>
              </table>
            </div>
            <div v-else class="preview-label empty"></div>
            <div v-if="slotIndex(row * 2 - 1)! < page.length" class="preview-label">
              <table>
                <tbody>
                <tr>
                  <td class="p-a">名称及规格</td>
                  <td class="p-bc p-name" colspan="2">{{ page[slotIndex(row * 2 - 1)!]!.name_spec }}</td>
                  <td class="p-qr" rowspan="5"><img class="p-qr-img" :src="qrOf(page[slotIndex(row * 2 - 1)!]!)" alt="二维码" /></td>
                </tr>
                <tr><td class="p-a">品　号</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 1)!]!.repo_no }}</td></tr>
                <tr><td class="p-a">生产批号</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 1)!]!.batch_no }}</td></tr>
                <tr><td class="p-a">最小包装数量</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 1)!]!.min_pack_qty }}PCS</td></tr>
                <tr><td class="p-a">内包装数量</td><td class="p-bc" colspan="2">{{ page[slotIndex(row * 2 - 1)!]!.inner_pack_qty }}（{{ page[slotIndex(row * 2 - 1)!]!.inner_pack_unit || '袋' }}）</td></tr>
                <tr><td class="p-a">包装数量</td><td class="p-pack" colspan="3">{{ page[slotIndex(row * 2 - 1)!]!.pack_qty }}PCS</td></tr>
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
import { computed, onMounted, reactive, ref, shallowRef, watch } from 'vue'
import { MessagePlugin } from 'tdesign-vue-next'
import { invoke } from '@tauri-apps/api/core'
import QRCode from 'qrcode'
import presetsData from './box_label_presets.json'
import { confirmDialog } from '../utils/dialog'
import {
  normalizePreset,
  PRESET_STORAGE_KEY,
  removePreset,
  SOURCE_BUILTIN,
  SOURCE_LOCAL,
  upsertPreset,
  type BoxLabelPreset,
} from '../utils/boxLabelPresetStore'
import { boxLabelPresetApi } from '../api'

type Preset = BoxLabelPreset

// 产品模板：存本机 SQLite（meta 表 box_label_presets），随数据文件 / 备份 / 完整数据包一起走。
// 首次使用（该数据文件从未存过模板）用出厂内置模板初始化并落库；
// 之后 SQLite 为唯一依据（用户把模板删空后不会复活内置模板）。
const presets = ref<Preset[]>([])

function parsePresetsJson(raw: string): Preset[] {
  try {
    const data = JSON.parse(raw)
    if (!Array.isArray(data)) return []
    return data.map((d) => normalizePreset(d)).filter((p): p is Preset => !!p)
  } catch {
    return []
  }
}

// 从 SQLite 加载模板；首次使用初始化内置模板（优先迁移旧 localStorage 里的本机模板）。
async function loadPresets() {
  try {
    const raw = await boxLabelPresetApi.get()
    if (raw === null) {
      let legacyRaw: string | null = null
      try {
        legacyRaw = localStorage.getItem(PRESET_STORAGE_KEY)
      } catch {
        legacyRaw = null
      }
      const init: Preset[] = legacyRaw !== null
        ? parsePresetsJson(legacyRaw)
        : (presetsData as unknown[]).map((s) => normalizePreset(s, SOURCE_BUILTIN)).filter((p): p is Preset => !!p)
      // 落库：即使是空数组也写入，标记「已初始化」（用户删空后不再复活内置模板）
      await boxLabelPresetApi.save(JSON.stringify(init))
      presets.value = init
    } else {
      presets.value = parsePresetsJson(raw)
    }
  } catch (e) {
    MessagePlugin.error('读取产品模板失败：' + (e instanceof Error ? e.message : String(e)))
    presets.value = []
  }
}

// 重新从 SQLite 读取（外部改动后的同步入口）
async function reloadPresets() {
  await loadPresets()
}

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
  qad_code: string
  batch_no: string
  delivery_date: string
  min_pack_qty: number
  inner_pack_qty: number
  inner_pack_unit: string
  pack_qty: number
  qty: number
}

// ---- 包装数量的推导规则 ----------------------------------------------------
// 每箱总数量（包装数量）= 包数（内包装数量）× 单包数量（最小包装数量）。
// 标签上印的总数必须与实物装箱构成一致，否则标签总数与实际装箱对不上账，
// 因此包装数量不作为一个独立手填字段，而是由构成推导（见下方 watch 与 UI 提示）。
function expectedPackQty(row: Pick<BoxLabelRow, 'min_pack_qty' | 'inner_pack_qty'>): number {
  const perPack = Math.max(0, Math.floor(Number(row.min_pack_qty) || 0))
  const packs = Math.max(0, Math.floor(Number(row.inner_pack_qty) || 0))
  if (perPack <= 0 || packs <= 0) return 0
  return perPack * packs
}

/// 包装数量当前是否与构成一致（即自动推导值）。
function isPackQtyAuto(row: BoxLabelRow): boolean {
  const expected = expectedPackQty(row)
  return expected > 0 && Number(row.pack_qty) === expected
}

/// 按构成修正某行的包装数量。
function applyExpectedPackQty(row: BoxLabelRow) {
  const expected = expectedPackQty(row)
  if (expected > 0) row.pack_qty = expected
}

// 打印数量默认值：一页 A4 排 10 张标签（5 行 × 2 列），默认按整页出。
const DEFAULT_PRINT_QTY = 10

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
  // 所有字段直接带默认值（取自产品模板，当前为 CHCQP00264），
  // 新增/清空后即为可打印状态，而不是空输入框
  const p = presets.value.find(item => item.type === '包装箱标识') ?? presets.value[0]
  const inner = p ? parseInner(p.inner_pack_qty || p.min_pack_qty) : null
  const perPack = p?.min_pack_qty ? parseQty(p.min_pack_qty) : 2500
  const packs = inner?.qty || 4
  const expected = perPack * packs
  return {
    name_spec: p?.name_spec || '',
    repo_no: p?.repo_no || '',
    qad_code: p?.qad_code || '',
    batch_no: p?.batch_no || '',
    delivery_date: todayStr(),
    min_pack_qty: perPack,
    inner_pack_qty: packs,
    inner_pack_unit: inner?.unit || '袋',
    // 包装数量由「包数 × 单包数量」推导；仅当构成缺失时才回退模板的 packQty
    pack_qty: expected > 0 ? expected : (p?.pack_qty ? parseQty(p.pack_qty) : perPack),
    qty: DEFAULT_PRINT_QTY,
  }
}

function buildInitialRows(): BoxLabelRow[] {
  if (!persisted?.rows) return [blankRow()]
  if (persisted.rows.length === 0) return []
  // 历史持久化数据里若「包装数量」与「包数 × 单包数量」不符，按构成校正
  // （原手填总数会让标签总数与实物装箱对不上，正是标签总数对不上的根因）
  let fixed = 0
  const list = persisted.rows.map(r => {
    const merged = { ...blankRow(), ...r, qty: r.qty ?? DEFAULT_PRINT_QTY }
    const expected = expectedPackQty(merged)
    if (expected > 0 && Number(merged.pack_qty) !== expected) {
      fixed++
      merged.pack_qty = expected
    }
    return merged
  })
  if (fixed > 0) {
    console.info(`[box-label] 已按「包数 × 单包数量」校正 ${fixed} 行包装数量`)
  }
  return list
}

const rows = reactive<BoxLabelRow[]>([])
let rowsInitialized = false
function initRows() {
  if (rowsInitialized) return
  rowsInitialized = true
  rows.splice(0, rows.length, ...buildInitialRows())
}

// 包装数量联动：改「包数」或「单包数量」→ 包装数量随之重算。
// 仅当改动前该行仍与构成一致（即未经人工改写）才覆盖；人工改写过的行保留原值，
// 由 UI 显示不一致提示交人工确认——程序不强行覆盖人工判断（业务规则由人定）。
watch(
  () => rows.map(r => [Number(r.min_pack_qty) || 0, Number(r.inner_pack_qty) || 0] as const),
  (next, prev) => {
    if (!prev || next.length !== prev.length) return
    for (let i = 0; i < next.length; i++) {
      const row = rows[i]
      const before = prev[i]
      if (!row || !before) continue
      const oldExpected = before[0] * before[1]
      if (oldExpected > 0 && Number(row.pack_qty) === oldExpected) {
        applyExpectedPackQty(row)
      }
    }
  }
)

function addRow() {
  rows.push(blankRow())
}
function removeRow(index: number) {
  // 允许删除最后一行（删空后显示空状态提示，新增/从模板新增可恢复）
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
  if (!kw) return presets.value
  return presets.value.filter(p => {
    return [p.name_spec, p.repo_no, p.qad_code, p.batch_no, p.source]
      .some(v => v && v.toLowerCase().includes(kw))
  })
})

function fillRowFromPreset(row: BoxLabelRow, preset: Preset) {
  row.name_spec = preset.name_spec || row.name_spec
  row.repo_no = preset.repo_no || row.repo_no
  row.qad_code = preset.qad_code || row.qad_code
  row.batch_no = preset.batch_no || row.batch_no
  if (preset.min_pack_qty) row.min_pack_qty = parseQty(preset.min_pack_qty)
  const inner = parseInner(preset.inner_pack_qty || preset.min_pack_qty)
  row.inner_pack_qty = inner.qty
  row.inner_pack_unit = inner.unit
  // 包装数量随「包数 × 单包数量」推导；构成缺失时才回退模板值
  const expected = expectedPackQty(row)
  row.pack_qty = expected > 0 ? expected : (preset.pack_qty ? parseQty(preset.pack_qty) : row.min_pack_qty)
  if (preset.company) companyName.value = preset.company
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

// 保存当前标签卡为本机模板（按品号 upsert：已有该品号则覆盖，否则新增）
const savingPreset = ref(false)
async function saveRowAsPreset(row: BoxLabelRow) {
  if (!row.repo_no) {
    MessagePlugin.warning('品号为空，无法保存模板')
    return
  }
  savingPreset.value = true
  try {
    const preset: Preset = {
      source: SOURCE_LOCAL,
      type: '包装箱标识',
      name_spec: row.name_spec,
      repo_no: row.repo_no.trim(),
      qad_code: row.qad_code,
      batch_no: row.batch_no,
      min_pack_qty: row.min_pack_qty ? `${row.min_pack_qty}PCS` : '',
      inner_pack_qty: row.inner_pack_qty ? `${row.inner_pack_qty}（${row.inner_pack_unit || '袋'}）` : '',
      pack_qty: row.pack_qty ? `${row.pack_qty}PCS` : '',
      company: companyName.value,
      print_type: 'qrcode',
      savedAt: new Date().toISOString(),
    }
    const next = upsertPreset(presets.value, preset)
    try {
      await boxLabelPresetApi.save(JSON.stringify(next))
    } catch (e) {
      // 写库失败必须让用户知道，否则界面看着成功、刷新就没了
      MessagePlugin.error('保存模板失败：' + (e instanceof Error ? e.message : String(e)))
      return
    }
    presets.value = next
    MessagePlugin.success(`已保存模板：${row.repo_no}`)
  } finally {
    savingPreset.value = false
  }
}

// 删除模板（存本机 SQLite）。
async function deletePreset(preset: Preset) {
  try {
    await confirmDialog({
      header: '删除模板',
      body: `确定删除「${preset.name_spec || preset.repo_no}」？删除后无法恢复。`,
      theme: 'warning',
      confirmText: '删除',
    })
  } catch {
    return // 用户取消
  }
  const next = removePreset(presets.value, preset.repo_no)
  if (next.length === presets.value.length) {
    MessagePlugin.warning('该模板已不存在，列表已刷新')
    await reloadPresets()
    return
  }
  try {
    await boxLabelPresetApi.save(JSON.stringify(next))
  } catch (e) {
    MessagePlugin.error('删除失败：' + (e instanceof Error ? e.message : String(e)))
    return
  }
  presets.value = next
  MessagePlugin.success(`已删除模板：${preset.repo_no || preset.name_spec}`)
}

/// 今日日期（YYYY-MM-DD）：送货时间默认值
function todayStr(): string {
  const d = new Date()
  const m = String(d.getMonth() + 1).padStart(2, '0')
  const day = String(d.getDate()).padStart(2, '0')
  return `${d.getFullYear()}-${m}-${day}`
}

/// 二维码内容：公司编码-QAD码-送货时间(8位数字)-每箱总数量
/// 送货时间为手动选择的送货当天日期（YYYY-MM-DD 存储，二维码内去分隔符）
function qrContent(r: BoxLabelRow): string {
  const delivery = String(r.delivery_date ?? '').replace(/[^0-9]/g, '')
  return `${String(companyCode.value ?? '').trim()}-${String(r.qad_code ?? '').trim()}-${delivery}-${r.pack_qty ?? ''}`
}

// 二维码缓存：**以内容字符串为键**（内容寻址），而非以行对象引用为键。
// 历史 bug：曾用 `Map<BoxLabelRow, string>` + `if (qrOf(row)) return`，
// 行对象引用在编辑过程中恒定不变 → 该行二维码只在首次生成，之后无论数量/品号/
// 送货时间怎么改都永远复用旧图，表现为「标签文本 4包×2500=10000，二维码却还是旧值」。
// 内容寻址后：内容变 → 键变 → 缓存天然失效并重新生成；内容相同的多行共享同一张图。
const qrMap = shallowRef(new Map<string, string>())

function setQr(text: string, url: string) {
  if (qrMap.value.get(text) === url) return
  const m = new Map(qrMap.value)
  m.set(text, url)
  qrMap.value = m
}

function qrOf(row: BoxLabelRow): string | undefined {
  return qrMap.value.get(qrContent(row))
}

/** 丢弃当前表单已不再引用的二维码（内容寻址，改回原值时可再次命中缓存）。 */
function pruneQrCache() {
  const live = new Set(rows.map(r => qrContent(r)))
  const m = new Map<string, string>()
  for (const [k, v] of qrMap.value) if (live.has(k)) m.set(k, v)
  if (m.size !== qrMap.value.size) qrMap.value = m
}

async function generateQr(row: BoxLabelRow) {
  const text = qrContent(row)
  if (qrMap.value.get(text)) return
  try {
    const url = await QRCode.toDataURL(text, {
      width: 400,
      margin: 0, // 静区白边压到 0，二维码在单元格内尽量占满（单元格自身留有 0.6mm 内边距）
      errorCorrectionLevel: 'M',
    })
    setQr(text, url)
    pruneQrCache()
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
    if (!rowsInitialized) return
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

onMounted(async () => {
  await loadPresets()
  initRows()
})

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
  const invalid = rows.findIndex(r => !r.name_spec || !r.repo_no || !r.qad_code || !r.batch_no || !r.delivery_date || !r.pack_qty)
  if (invalid >= 0) {
    MessagePlugin.warning(`第 ${invalid + 1} 行：名称/品号/QAD编码/批号/送货时间/包装数量不能为空`)
    return
  }
  printing.value = true
  try {
    await Promise.all(rows.map(row => generateQr(row)))
    await new Promise(resolve => setTimeout(resolve, 100))

    const html = buildPrintHtml()
    // macOS WKWebView 不支持 window.print() / iframe.print()：改走 Rust 原生 NSPrintOperation 打印。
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

function escapeHtml(s: string): string {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
}

function buildPrintHtml(): string {
  const css = `
    * { box-sizing: border-box; margin: 0; padding: 0; }
    @page { size: A4 portrait; margin: 0mm; }
    body { font-family: '微软雅黑', 'SimSun', sans-serif; color: #000; background: #fff; }
    /* 标签实体尺寸 97×53mm（对齐原版 97mm 并略加高）；边框颜色调淡。
       宽度精确铺满 A4：左右外侧各 4mm，中间裁切线两侧 8mm（= 外侧两倍，中间剪开）。
       页面用固定标签尺寸，避免浏览器打印缩放把标签吞小。 */
    .page {
      display: grid;
      grid-template-columns: repeat(2, 97mm);
      grid-auto-rows: 53mm;
      gap: 5mm 8mm;
      /* A4 高 297mm：5 行标签 + 行距 = 285mm，剩余 12mm 上下各 6mm（顶部内边距实现） */
      padding: 6mm 4mm 0;
      page-break-after: always;
    }
    .page:last-child { page-break-after: auto; }
    .label {
      position: relative;
      border: 0.5pt solid #999;
      background: #fff;
      overflow: hidden;
      display: flex;
      flex-direction: column;
    }
    .label.empty {
      border: none;
      background: transparent;
    }
    .label table {
      width: 100%;
      flex: 1 1 auto;
      border-collapse: collapse; table-layout: fixed;
    }
    .label td {
      border: 0.5pt solid #999;
      padding: 0.8mm 1.2mm;
      vertical-align: middle;
      font-size: 9.5pt;
      overflow: hidden;
      height: 6.5mm;
    }
    .label td.a { width: 22%; font-size: 9pt; white-space: nowrap; text-align: left; }
    .label td.bc { text-align: center; }
    .label td.qr-cell { width: 35%; padding: 0.6mm; vertical-align: middle; text-align: center; position: relative; }
    .label td.pack { text-align: center; font-size: 10.5pt; }
    .label td.company { text-align: center; font-size: 10pt; height: 6.5mm; white-space: nowrap; }
    .label td.name-val { font-size: 9pt; text-align: center; word-break: break-all; }
    /* qr-img 放在 qr-cell 内：随单元格垂直居中（vertical-align: middle + text-align: center），
       5.5px 内边距让二维码比满格略小、四周留白，object-fit: contain 保持等比 */
    .label .qr-img {
      position: absolute;
      inset: 0;
      margin: auto;
      width: calc(100% - 2px);
      height: calc(100% - 2px);
      padding: 5.5px;
      box-sizing: border-box;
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
            <table>
              <tbody>
              <tr>
                <td class="a">名称及规格</td>
                <td class="bc name-val" colspan="2">${escapeHtml(r.name_spec)}</td>
                <td class="qr-cell" rowspan="5"><img class="qr-img" src="${qr}" alt="" /></td>
              </tr>
              <tr><td class="a">品　号</td><td class="bc" colspan="2">${escapeHtml(r.repo_no)}</td></tr>
              <tr><td class="a">生产批号</td><td class="bc" colspan="2">${escapeHtml(r.batch_no)}</td></tr>
              <tr><td class="a">最小包装数量</td><td class="bc" colspan="2">${r.min_pack_qty}PCS</td></tr>
              <tr><td class="a">内包装数量</td><td class="bc" colspan="2">${r.inner_pack_qty}（${escapeHtml(r.inner_pack_unit || '袋')}）</td></tr>
              <tr><td class="a">包装数量</td><td class="pack" colspan="3">${r.pack_qty}PCS</td></tr>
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
.config-form { background: var(--surface-muted); padding: 12px 16px; border-radius: 8px; display: flex; align-items: flex-end; gap: 24px; flex-wrap: wrap; }
.config-form .form-actions { margin-left: auto; display: flex; gap: 10px; }
.config-item { display: flex; flex-direction: column; gap: 4px; }
.config-item .field-label { font-size: 12px; color: var(--text-muted); }
.rows-editor { display: flex; flex-direction: column; gap: 12px; }
.editor-toolbar { display: flex; align-items: center; justify-content: space-between; }
.toolbar-actions { display: flex; gap: 8px; }
.editor-title { font-size: 15px; font-weight: 600; color: var(--text-primary); }
.label-card { background: var(--card-bg); border: 1px solid var(--border); border-radius: 10px; padding: 12px 16px 14px; }
.rows-empty { padding: 24px; text-align: center; color: var(--text-muted); border: 1px dashed var(--border); border-radius: 10px; }
.card-head { display: flex; align-items: center; justify-content: space-between; margin-bottom: 10px; padding-bottom: 8px; border-bottom: 1px solid var(--border); }
.card-actions { display: flex; gap: 8px; }
.card-index { font-size: 13px; font-weight: 600; color: var(--text-primary); }
.card-body { display: grid; grid-template-columns: 1fr 1fr; gap: 18px 48px; }
.field-row { max-width: 480px; }
.field-row-full { max-width: 760px; }
.field-row { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.field-row-full { grid-column: 1 / -1; }
.field-label { font-size: 12px; color: var(--text-muted); }
.input-with-unit { display: flex; align-items: center; gap: 6px; }
.num-input { width: 100%; flex: 1; }
.date-input { width: 100%; }
.unit { color: var(--text-muted); font-size: 12px; white-space: nowrap; }
/* 包装数量推导说明：一致时灰色公式，不一致时橙色告警 + 一键修正 */
.qty-formula { margin: 0; font-size: 11px; line-height: 1.5; color: var(--text-muted); }
.qty-formula.warn { color: #d97706; }
.qty-formula .qty-fix {
  margin-left: 6px;
  color: var(--primary-color, #409eff);
  cursor: pointer;
  text-decoration: underline;
  white-space: nowrap;
}
.preview-title { font-size: 16px; margin: 0 0 10px; color: var(--text-primary); }
.print-preview { background: var(--card-bg); padding: 16px; border-radius: 8px; }
.preview-pages { display: flex; flex-direction: column; gap: 16px; }
.preview-page {
  display: grid;
  grid-template-columns: 1fr 1fr;
  grid-auto-rows: auto;
  gap: 12px 16px;
  padding: 0 8px;
}

/* 预览标签保持与打印一致的 97:53 比例，避免窗口宽度变化时二维码列忽宽忽窄 */
.preview-label { position: relative; aspect-ratio: 97 / 53; border: 1px solid #a6a6a6; border-radius: 2px; background: #fff; color: #000; overflow: hidden; display: flex; flex-direction: column; }
.preview-label.empty { border-color: transparent; }
.preview-label table { width: 100%; flex: 1 1 auto; border-collapse: collapse; table-layout: fixed; }
.preview-label td { border: 1px solid #a6a6a6; padding: 2px 4px; vertical-align: middle; font-size: 10px; height: 23px; }
.preview-label .p-a { width: 22%; text-align: left; white-space: nowrap; font-size: 10px; }
.preview-label .p-bc { text-align: center; word-break: break-all; }
.preview-label .p-name { font-size: 9px; }
.preview-label .p-qr { width: 35%; padding: 1px; vertical-align: middle; text-align: center; height: auto; position: relative; }
.preview-label .p-qr-img {
  position: absolute;
  inset: 0;
  margin: auto;
  width: calc(100% - 2px);
  height: calc(100% - 2px);
  padding: 5.5px;
  box-sizing: border-box;
  object-fit: contain;
}
.preview-label .p-pack { text-align: center; font-size: 10px; }
.preview-label .p-company { text-align: center; font-size: 10px; height: 28px; white-space: nowrap; }

/* 产品模板选择对话框 */
.preset-dialog-body { display: flex; flex-direction: column; gap: 12px; max-height: 480px; }
.preset-list { flex: 1; overflow-y: auto; border: 1px solid var(--border); border-radius: 8px; }
.preset-item {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 10px 14px;
  border-bottom: 1px solid var(--border);
  cursor: pointer;
  transition: background 0.15s;
}
.preset-item:last-child { border-bottom: none; }
.preset-item:hover { background: var(--primary-bg, rgba(64, 158, 255, 0.08)); }
.preset-item-main { flex: 1; min-width: 0; }
.preset-del { flex: 0 0 auto; opacity: 0.5; }
.preset-item:hover .preset-del { opacity: 1; }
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
.preset-hint { font-size: 12px; color: var(--text-muted); }
.preset-empty { padding: 24px; text-align: center; color: var(--text-muted); font-size: 13px; }
</style>
