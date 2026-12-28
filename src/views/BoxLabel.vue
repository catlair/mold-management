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
          <t-input v-model="companyName" style="width: 220px" placeholder="请输入公司名称" />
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
          <t-radio-group v-model="editorMode" variant="default-filled" size="small" @change="onEditorModeChange">
            <t-radio-button value="guided">引导填写</t-radio-button>
            <t-radio-button value="full">完整编辑</t-radio-button>
          </t-radio-group>
          <template v-if="editorMode === 'full'">
            <t-button @click="openPresetDialog(-1)" theme="success" variant="outline" size="small">
              <template #icon><t-icon name="folder-open" /></template>
              从模板新增
            </t-button>
            <t-button @click="addRow" theme="primary" variant="outline" size="small">
              <template #icon><t-icon name="add" /></template>
              新增标签
            </t-button>
          </template>
        </div>
      </div>

      <!-- ===== 引导填写模式（默认）：选货 → 发货信息 → 批号与数量 → 预览打印 ===== -->
      <div v-if="editorMode === 'guided'" class="guided-editor">
        <div class="guided-steps" role="tablist">
          <button
            v-for="(s, i) in GUIDE_STEPS"
            :key="s"
            type="button"
            class="guided-step-tab"
            :class="{ active: guidedStep === i, done: guidedStep > i }"
            @click="guidedStep = i"
          >
            <span class="guided-step-no">{{ i + 1 }}</span>
            <span>{{ s }}</span>
          </button>
        </div>

        <!-- 第 1 步：选货（可多选模板） -->
        <div v-if="guidedStep === 0" class="guided-step-body">
          <div class="guided-step-title">选择货物（可多选，来自本机产品模板）</div>
          <t-input v-model="guidedKeyword" placeholder="搜索产品名称 / 品号 / QAD 编码" clearable class="guided-search">
            <template #prefix-icon><t-icon name="search" /></template>
          </t-input>
          <div class="guided-preset-list">
            <div
              v-for="p in guidedFilteredPresets"
              :key="p.repo_no"
              class="guided-preset-item"
              :class="{ selected: isPresetSelected(p) }"
              @click="togglePresetSelection(p)"
            >
              <t-icon :name="isPresetSelected(p) ? 'check-circle-filled' : 'circle'" class="guided-check" />
              <div class="guided-preset-main">
                <div class="guided-preset-name">{{ p.name_spec }}</div>
                <div class="preset-item-meta">
                  <span class="tag">品号 {{ p.repo_no }}</span>
                  <span v-if="p.qad_code" class="tag">QAD {{ p.qad_code }}</span>
                  <span class="tag">{{ p.min_pack_qty || '-' }} × {{ p.inner_pack_qty || '-' }}</span>
                </div>
              </div>
            </div>
            <div v-if="guidedFilteredPresets.length === 0" class="preset-empty">未找到匹配的产品模板</div>
          </div>
          <div class="guided-actions">
            <span class="guided-count">已选 {{ rows.length }} 款货物</span>
            <t-button variant="outline" @click="guidedManualAdd">手动添加一行（完整编辑）</t-button>
            <t-button theme="primary" :disabled="rows.length === 0" @click="guidedNext">下一步：发货信息</t-button>
          </div>
        </div>

        <!-- 第 2 步：发货信息（送货时间默认本次共用） -->
        <div v-else-if="guidedStep === 1" class="guided-step-body">
          <div class="guided-step-title">本次发货信息</div>
          <div v-if="!perRowDelivery" class="guided-field">
            <label class="field-label">送货时间（本次所有货物共用）</label>
            <t-date-picker v-model="sharedDeliveryDate" value-type="YYYY-MM-DD" size="large" class="date-input" @change="applySharedDeliveryDate" />
          </div>
          <t-checkbox v-model="perRowDelivery" @change="onPerRowDeliveryChange">各货物送货时间不同</t-checkbox>
          <div v-if="perRowDelivery" class="guided-row-list">
            <div v-for="(row, rIndex) in rows" :key="rIndex" class="guided-row-line">
              <span class="guided-row-name">{{ row.name_spec || row.repo_no }}</span>
              <t-date-picker v-model="row.delivery_date" value-type="YYYY-MM-DD" size="medium" />
            </div>
          </div>
          <div v-else class="guided-row-list">
            <div v-for="(row, rIndex) in rows" :key="rIndex" class="guided-row-line">
              <span class="guided-row-name">{{ row.name_spec || row.repo_no }}</span>
              <span class="guided-row-meta">品号 {{ row.repo_no }}</span>
            </div>
          </div>
          <div class="guided-actions">
            <t-button variant="outline" @click="guidedStep = 0">上一步</t-button>
            <t-button theme="primary" @click="guidedNext">下一步：批号与数量</t-button>
          </div>
        </div>

        <!-- 第 3 步：批号与数量（模板字段只读，包装字段可展开修改） -->
        <div v-else-if="guidedStep === 2" class="guided-step-body">
          <div class="guided-step-title">填写生产批号与打印数量</div>
          <div class="guided-row-table">
            <div v-for="(row, rIndex) in rows" :key="rIndex" class="guided-row-card">
              <div class="guided-row-head">
                <span class="guided-row-name">{{ row.name_spec || row.repo_no }}</span>
                <span class="guided-row-meta">品号 {{ row.repo_no }}<template v-if="row.qad_code"> · QAD {{ row.qad_code }}</template></span>
              </div>
              <div class="guided-row-fields">
                <div class="guided-field">
                  <label class="field-label">生产批号</label>
                  <t-input v-model="row.batch_no" placeholder="生产批号" size="large" @change="onBatchChange(row)" />
                </div>
                <div class="guided-field">
                  <label class="field-label">打印数量</label>
                  <t-input-number v-model="row.qty" :min="1" :max="999" size="large" :theme="'column'" class="num-input" />
                </div>
              </div>
              <div class="guided-pack-summary">
                <span>包装：{{ row.min_pack_qty }}PCS × {{ row.inner_pack_qty }}{{ row.inner_pack_unit || '袋' }} = {{ row.pack_qty }}PCS</span>
                <span class="guided-pack-edit" role="button" tabindex="0" @click="togglePackaging(rIndex)">
                  {{ expandedPackaging[rIndex] ? '收起' : '修改' }}
                </span>
              </div>
              <div v-if="expandedPackaging[rIndex]" class="guided-pack-edit-fields">
                <div class="guided-field">
                  <label class="field-label">最小包装数量</label>
                  <div class="input-with-unit">
                    <t-input-number v-model="row.min_pack_qty" :min="0" :step="100" size="large" :theme="'column'" class="num-input" />
                    <span class="unit">PCS</span>
                  </div>
                </div>
                <div class="guided-field">
                  <label class="field-label">内包装数量</label>
                  <div class="input-with-unit">
                    <t-input-number v-model="row.inner_pack_qty" :min="0" :step="1" size="large" :theme="'column'" class="num-input" />
                    <t-input v-model="row.inner_pack_unit" placeholder="袋" size="large" style="width: 64px" />
                  </div>
                </div>
                <div class="guided-field">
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
              </div>
            </div>
          </div>
          <div class="guided-actions">
            <t-button variant="outline" @click="guidedStep = 1">上一步</t-button>
            <t-button theme="primary" @click="guidedNext">下一步：预览打印</t-button>
          </div>
        </div>

        <!-- 第 4 步：确认并打印 -->
        <div v-else class="guided-step-body">
          <div class="guided-step-title">确认并打印</div>
          <t-descriptions :column="3" border size="small">
            <t-descriptions-item label="货物款数">{{ rows.length }} 款</t-descriptions-item>
            <t-descriptions-item label="标签总数">{{ totalPrintQty }} 张</t-descriptions-item>
            <t-descriptions-item label="送货时间">{{ perRowDelivery ? '各货物不同' : sharedDeliveryDate }}</t-descriptions-item>
          </t-descriptions>
          <div class="guided-summary-list">
            <div v-for="(row, rIndex) in rows" :key="rIndex" class="guided-summary-item">
              <span>{{ row.name_spec || row.repo_no }}</span>
              <span class="guided-row-meta">品号 {{ row.repo_no }} · 批号 {{ row.batch_no || '—' }} · {{ row.qty }} 张</span>
            </div>
          </div>
          <div class="guided-actions">
            <t-button variant="outline" @click="guidedStep = 2">上一步</t-button>
            <t-button theme="primary" :loading="printing" @click="handlePrint">打印</t-button>
          </div>
        </div>
      </div>

      <template v-if="editorMode === 'full'">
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
            <t-input v-model="row.batch_no" placeholder="20260702" size="large" @change="onBatchChange(row)" />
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
      </template>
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
      <h2 class="preview-title">
        打印预览
        <span class="preview-count">共 {{ totalPrintQty }} 张（每种货物预览 1 张）</span>
      </h2>
      <div class="preview-pages">
        <div v-for="(page, pageIndex) in printGroups" :key="pageIndex" class="preview-page">
          <div v-for="(item, itemIndex) in page" :key="itemIndex" class="preview-label">
            <table>
              <tbody>
              <tr>
                <td class="p-a">名称及规格</td>
                <td class="p-bc p-name" colspan="2">{{ item.name_spec }}</td>
                <td class="p-qr" rowspan="5"><img class="p-qr-img" :src="qrOf(item)" alt="二维码" /></td>
              </tr>
              <tr><td class="p-a">品　号</td><td class="p-bc" colspan="2">{{ item.repo_no }}</td></tr>
              <tr><td class="p-a">生产批号</td><td class="p-bc" colspan="2">{{ item.batch_no }}</td></tr>
              <tr><td class="p-a">最小包装数量</td><td class="p-bc" colspan="2">{{ item.min_pack_qty }}PCS</td></tr>
              <tr><td class="p-a">内包装数量</td><td class="p-bc" colspan="2">{{ item.inner_pack_qty }}（{{ item.inner_pack_unit || '袋' }}）</td></tr>
              <tr><td class="p-a">包装数量</td><td class="p-pack" colspan="3">{{ item.pack_qty }}PCS</td></tr>
              <tr><td class="p-company" colspan="4">{{ companyName }}</td></tr>
              </tbody>
            </table>
          </div>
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
import { boxLabelPresetApi, boxLabelFormApi, companyInfoApi } from '../api'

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

function parsePersisted(raw: string | null): PersistedState | null {
  try {
    if (!raw) return null
    const data = JSON.parse(raw)
    if (!data || !Array.isArray(data.rows)) return null
    return data as PersistedState
  } catch {
    return null
  }
}

// 录入数据存 SQLite meta 表（随数据文件 / 备份 / 完整数据包一起走），不再放 localStorage。
let persisted: PersistedState | null = null
// 公司名称 / 公司代码来自全局设置（配置管理 → 系统与外观 → 公司信息），不再硬编码默认值
const companyCode = ref('')
const companyName = ref('')

async function loadPersisted() {
  let raw: string | null = null
  try {
    raw = await boxLabelFormApi.get()
  } catch (e) {
    console.warn('读取包装箱标识数据失败', e)
  }
  if (raw === null) {
    // 一次性迁移：旧 localStorage 里的录入数据搬进数据库，再删掉旧键
    try {
      const legacy = localStorage.getItem(STORAGE_KEY)
      const data = parsePersisted(legacy)
      if (data) {
        raw = legacy
        await boxLabelFormApi.save(legacy as string)
        localStorage.removeItem(STORAGE_KEY)
      }
    } catch { /* ignore */ }
  }
  const data = parsePersisted(raw)
  if (data) {
    persisted = data
    companyCode.value = data.companyCode ?? companyCode.value
    companyName.value = data.companyName ?? companyName.value
  }
  // 全局公司信息（配置管理 → 系统与外观 → 公司信息）：有就用全局；
  // 没有就把旧数据里的公司信息迁移成全局设置（不再硬编码公司名）
  try {
    const infoRaw = await companyInfoApi.get()
    const info = infoRaw ? JSON.parse(infoRaw) : null
    if (info && (info.name || info.code)) {
      if (info.name) companyName.value = info.name
      if (info.code) companyCode.value = info.code
    } else if (companyName.value || companyCode.value) {
      await companyInfoApi.save(JSON.stringify({ name: companyName.value, code: companyCode.value }))
    }
  } catch (e) {
    console.warn('读取公司信息失败', e)
  }
}

// 生产批号缓存：记住上次填写的批号，新行/新模板行默认带出（仍可改）
const LAST_BATCH_KEY = 'box-label-last-batch-no'
function loadLastBatchNo(): string {
  try {
    return localStorage.getItem(LAST_BATCH_KEY) || ''
  } catch {
    return ''
  }
}
const lastBatchNo = ref(loadLastBatchNo())
watch(lastBatchNo, (v) => {
  try {
    if (v) localStorage.setItem(LAST_BATCH_KEY, v)
  } catch { /* ignore */ }
})

function onBatchChange(row: BoxLabelRow) {
  const v = String(row.batch_no || '').trim()
  if (v) lastBatchNo.value = v
}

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
    batch_no: lastBatchNo.value || p?.batch_no || '',
    delivery_date: todayStr(),
    min_pack_qty: perPack,
    inner_pack_qty: packs,
    inner_pack_unit: inner?.unit || '袋',
    // 包装数量由「包数 × 单包数量」推导；仅当构成缺失时才回退模板的 packQty
    pack_qty: expected > 0 ? expected : (p?.pack_qty ? parseQty(p.pack_qty) : perPack),
    qty: DEFAULT_PRINT_QTY,
  }
}

/// 完全空白的一行（不从模板预填）：引导模式「手动添加一行」用
function emptyRow(): BoxLabelRow {
  return {
    name_spec: '',
    repo_no: '',
    qad_code: '',
    batch_no: lastBatchNo.value,
    delivery_date: sharedDeliveryDate.value || todayStr(),
    min_pack_qty: 0,
    inner_pack_qty: 0,
    inner_pack_unit: '袋',
    pack_qty: 0,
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

// ===== 录入模式：引导填写（默认）/ 完整编辑 =====
// 两种模式操作同一份 rows，切换只换视图，数据不丢。
const EDITOR_MODE_KEY = 'box-label-editor-mode'
type EditorMode = 'guided' | 'full'
function loadEditorMode(): EditorMode {
  try {
    return localStorage.getItem(EDITOR_MODE_KEY) === 'full' ? 'full' : 'guided'
  } catch {
    return 'guided'
  }
}
const editorMode = ref<EditorMode>(loadEditorMode())
function onEditorModeChange(val: string | number | boolean) {
  try {
    localStorage.setItem(EDITOR_MODE_KEY, String(val))
  } catch { /* ignore */ }
  guidedStep.value = 0
}

const GUIDE_STEPS = ['选货', '发货信息', '批号与数量', '预览打印'] as const
const guidedStep = ref(0)
const guidedKeyword = ref('')
const expandedPackaging = reactive<Record<number, boolean>>({})
const perRowDelivery = ref(false)
const sharedDeliveryDate = ref(todayStr())
const totalPrintQty = computed(() =>
  rows.reduce((n, r) => n + Math.max(1, Math.floor(Number(r.qty) || 1)), 0)
)

// 各行送货时间一致时，同步到共享日期；不一致时保留（由“各货物送货时间不同”逐行编辑）
watch(
  () => rows.map(r => r.delivery_date),
  (dates) => {
    if (dates.length && dates.every(d => d === dates[0])) sharedDeliveryDate.value = dates[0]
  },
  { immediate: true }
)

function applySharedDeliveryDate(val?: string | number | string[]) {
  const v = typeof val === 'string' ? val : sharedDeliveryDate.value
  if (!v) return
  sharedDeliveryDate.value = v
  if (!perRowDelivery.value) for (const r of rows) r.delivery_date = v
}

function onPerRowDeliveryChange(checked: boolean) {
  if (!checked) {
    for (const r of rows) r.delivery_date = sharedDeliveryDate.value
  }
}

function togglePackaging(i: number) {
  expandedPackaging[i] = !expandedPackaging[i]
}

const guidedFilteredPresets = computed(() => {
  const kw = guidedKeyword.value.trim().toLowerCase()
  if (!kw) return presets.value
  return presets.value.filter(p =>
    [p.name_spec, p.repo_no, p.qad_code, p.batch_no].some(v => v && v.toLowerCase().includes(kw))
  )
})

function isPresetSelected(p: Preset): boolean {
  return rows.some(r => r.repo_no === p.repo_no)
}

// 新建一行并完全由模板填充（产品固定字段 + 包装默认值；批号沿用旧模板值仅作预填）
function newRowFromPreset(p: Preset): BoxLabelRow {
  const row: BoxLabelRow = {
    name_spec: '',
    repo_no: '',
    qad_code: '',
    batch_no: '',
    delivery_date: perRowDelivery.value ? (sharedDeliveryDate.value || todayStr()) : (sharedDeliveryDate.value || todayStr()),
    min_pack_qty: 0,
    inner_pack_qty: 0,
    inner_pack_unit: '袋',
    pack_qty: 0,
    qty: DEFAULT_PRINT_QTY,
  }
  fillRowFromPreset(row, p)
  // 生产批号：优先用上次填写的缓存，其次旧模板里的批号（仅作预填）
  row.batch_no = lastBatchNo.value || row.batch_no
  return row
}

function togglePresetSelection(p: Preset) {
  if (isPresetSelected(p)) {
    // 取消勾选：移除该模板对应的所有行
    for (let i = rows.length - 1; i >= 0; i--) {
      if (rows[i].repo_no === p.repo_no) rows.splice(i, 1)
    }
    return
  }
  rows.push(newRowFromPreset(p))
}

// 不在模板里的货物：新增空白行并切到完整编辑
function guidedManualAdd() {
  rows.push(emptyRow())
  editorMode.value = 'full'
  try { localStorage.setItem(EDITOR_MODE_KEY, 'full') } catch { /* ignore */ }
  MessagePlugin.info('已切换到完整编辑，请填写货物信息')
}

function guidedNext() {
  if (guidedStep.value === 0) {
    if (rows.length === 0) {
      MessagePlugin.warning('请至少选择一款货物')
      return
    }
    guidedStep.value = 1
  } else if (guidedStep.value === 1) {
    if (perRowDelivery.value) {
      const missing = rows.findIndex(r => !r.delivery_date)
      if (missing >= 0) {
        MessagePlugin.warning(`第 ${missing + 1} 款货物：请选择送货时间`)
        return
      }
    } else if (!sharedDeliveryDate.value) {
      MessagePlugin.warning('请选择送货时间')
      return
    } else {
      for (const r of rows) r.delivery_date = sharedDeliveryDate.value
    }
    guidedStep.value = 2
  } else if (guidedStep.value === 2) {
    const noBatch = rows.findIndex(r => !String(r.batch_no || '').trim())
    if (noBatch >= 0) {
      MessagePlugin.warning(`第 ${noBatch + 1} 款货物：生产批号不能为空`)
      return
    }
    const badQty = rows.findIndex(r => !(Number(r.qty) >= 1))
    if (badQty >= 0) {
      MessagePlugin.warning(`第 ${badQty + 1} 款货物：打印数量至少为 1`)
      return
    }
    // 包装数量（PCS）为 0 时也在这里拦下，不要等到点「打印」才提示
    const badMinPack = rows.findIndex(r => !(Number(r.min_pack_qty) > 0))
    if (badMinPack >= 0) {
      MessagePlugin.warning(`第 ${badMinPack + 1} 款货物：最小包装数量(PCS)必须大于 0`)
      return
    }
    const badInnerPack = rows.findIndex(r => !(Number(r.inner_pack_qty) > 0))
    if (badInnerPack >= 0) {
      MessagePlugin.warning(`第 ${badInnerPack + 1} 款货物：内包装数量必须大于 0`)
      return
    }
    const badPack = rows.findIndex(r => !(Number(r.pack_qty) > 0))
    if (badPack >= 0) {
      MessagePlugin.warning(`第 ${badPack + 1} 款货物：包装数量(PCS)必须大于 0`)
      return
    }
    guidedStep.value = 3
  }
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
  // 公司信息是全局设置，清空标签不改它
  guidedStep.value = 0
  perRowDelivery.value = false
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
  // 公司名用全局设置，不再被模板里的 company 覆盖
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

/** 标签行 → 模板记录（保存/自动补全共用同一套字段映射） */
function rowToPreset(row: BoxLabelRow): Preset {
  return {
    source: SOURCE_LOCAL,
    type: '包装箱标识',
    name_spec: row.name_spec,
    repo_no: String(row.repo_no || '').trim(),
    qad_code: row.qad_code,
    // 生产批号每次发货不同，不进模板（旧模板里的批号仅作预填提示）
    batch_no: '',
    min_pack_qty: row.min_pack_qty ? `${row.min_pack_qty}PCS` : '',
    inner_pack_qty: row.inner_pack_qty ? `${row.inner_pack_qty}（${row.inner_pack_unit || '袋'}）` : '',
    pack_qty: row.pack_qty ? `${row.pack_qty}PCS` : '',
    company: companyName.value,
    print_type: 'qrcode',
    savedAt: new Date().toISOString(),
  }
}

// 打印校验通过后：自动把标签数据补进产品模板（按品号）
//  - 模板不存在 → 新增一条
//  - 模板已存在 → 只补模板里还空着的字段；模板已有值的一律保留（新标签改了也不覆盖）
const PRESET_FILL_KEYS: (keyof Preset)[] = ['name_spec', 'qad_code', 'min_pack_qty', 'inner_pack_qty', 'pack_qty', 'company']
async function autoSaveLabelPresets(): Promise<void> {
  let next = presets.value.map(p => ({ ...p }))
  let changed = false
  for (const row of rows) {
    if (!String(row.repo_no || '').trim()) continue
    const candidate = rowToPreset(row)
    const idx = next.findIndex(p => p.repo_no.trim() === candidate.repo_no.trim())
    if (idx < 0) {
      next.push(candidate)
      changed = true
      continue
    }
    const existing = { ...next[idx] }
    let filled = false
    for (const key of PRESET_FILL_KEYS) {
      if (!String(existing[key] ?? '').trim() && String(candidate[key] ?? '').trim()) {
        ;(existing as any)[key] = candidate[key]
        filled = true
      }
    }
    if (filled) {
      existing.savedAt = new Date().toISOString()
      next[idx] = existing
      changed = true
    }
  }
  if (!changed) return
  try {
    await boxLabelPresetApi.save(JSON.stringify(next))
    presets.value = next
  } catch (e) {
    // 自动补模板失败不影响打印，但要告知
    MessagePlugin.error('自动保存模板失败：' + (e instanceof Error ? e.message : String(e)))
  }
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
    const preset: Preset = rowToPreset(row)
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
let lastSaveError = ''
function schedulePersist() {
  if (!rowsInitialized) return
  if (saveTimer) clearTimeout(saveTimer)
  saveTimer = setTimeout(() => {
    boxLabelFormApi.save(JSON.stringify({
      companyCode: companyCode.value,
      companyName: companyName.value,
      rows: rows.map(r => ({ ...r })),
    })).catch((e) => {
      const msg = e instanceof Error ? e.message : String(e)
      // 同一错误只提示一次，避免每次输入都弹
      if (msg !== lastSaveError) {
        lastSaveError = msg
        MessagePlugin.error('保存包装箱标识数据失败：' + msg)
      }
    })
    // 公司信息同步写进全局设置（与配置管理里的公司信息是同一份）
    companyInfoApi.save(JSON.stringify({ name: companyName.value, code: companyCode.value })).catch(() => {})
  }, 300)
}

watch(
  () => rows.map(r => qrContent(r)),
  () => {
    schedulePersist()
    for (let i = 0; i < rows.length; i++) {
      void generateQr(rows[i])
    }
  },
  { immediate: true }
)
// 公司代码/公司名改了也要存
watch([companyCode, companyName], () => schedulePersist())

onMounted(async () => {
  await loadPresets()
  await loadPersisted()
  initRows()
})

// 屏幕预览：每种货物只显示 1 张（不按打印数量展开），并显示总张数；
// 实际打印时 buildPrintHtml 才按 qty 展开。
const printGroups = computed(() => {
  const groups: BoxLabelRow[][] = []
  for (let i = 0; i < rows.length; i += 10) {
    groups.push(rows.slice(i, i + 10))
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
  // 数量（PCS）必须大于 0（完整编辑模式下没有「下一步」把关，这里兜底）
  const badPackQty = rows.findIndex(r => !(Number(r.min_pack_qty) > 0) || !(Number(r.inner_pack_qty) > 0) || !(Number(r.pack_qty) > 0))
  if (badPackQty >= 0) {
    MessagePlugin.warning(`第 ${badPackQty + 1} 行：最小包装数量 / 内包装数量 / 包装数量必须大于 0`)
    return
  }
  printing.value = true
  try {
    // 校验通过 → 默认把标签数据补进产品模板（只补模板里空着的字段，已有的不覆盖）
    await autoSaveLabelPresets()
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

/* ===== 引导填写模式 ===== */
.guided-editor { display: flex; flex-direction: column; gap: 14px; }
.guided-steps { display: flex; gap: 8px; flex-wrap: wrap; }
.guided-step-tab {
  display: inline-flex; align-items: center; gap: 6px;
  padding: 6px 12px; border: 1px solid var(--border); border-radius: 16px;
  background: transparent; color: var(--text-secondary); font-size: 13px; cursor: pointer;
}
.guided-step-tab.active { border-color: var(--td-brand-color, #0052d9); color: var(--td-brand-color, #0052d9); font-weight: 600; }
.guided-step-tab.done { color: var(--text-primary); }
.guided-step-no {
  display: inline-flex; width: 18px; height: 18px; border-radius: 50%;
  align-items: center; justify-content: center; font-size: 12px; background: var(--surface-muted);
}
.guided-step-tab.active .guided-step-no { background: var(--td-brand-color, #0052d9); color: #fff; }
.guided-step-body {
  display: flex; flex-direction: column; gap: 12px;
  border: 1px solid var(--border); border-radius: 10px; padding: 14px 16px; background: var(--card-bg);
}
.guided-step-title { font-size: 14px; font-weight: 600; color: var(--text-primary); }
.guided-search { max-width: 480px; }
.guided-preset-list { display: flex; flex-direction: column; gap: 8px; max-height: 320px; overflow-y: auto; }
.guided-preset-item {
  display: flex; align-items: center; gap: 10px; padding: 10px 12px;
  border: 1px solid var(--border); border-radius: 8px; cursor: pointer;
}
.guided-preset-item.selected { border-color: var(--td-brand-color, #0052d9); background: var(--surface-muted); }
.guided-check { flex: 0 0 auto; font-size: 18px; color: var(--text-muted); }
.guided-preset-item.selected .guided-check { color: var(--td-brand-color, #0052d9); }
.guided-preset-main { min-width: 0; }
.guided-preset-name { font-weight: 600; font-size: 14px; color: var(--text-primary); }
.guided-actions { display: flex; align-items: center; gap: 8px; justify-content: flex-end; flex-wrap: wrap; }
.guided-count { margin-right: auto; color: var(--text-secondary); font-size: 13px; }
.guided-row-list { display: flex; flex-direction: column; gap: 8px; }
.guided-row-line {
  display: flex; align-items: center; justify-content: space-between; gap: 12px;
  padding: 8px 12px; border: 1px solid var(--border); border-radius: 8px;
}
.guided-row-name { font-size: 14px; color: var(--text-primary); }
.guided-row-meta { font-size: 12px; color: var(--text-muted); }
.guided-row-table { display: flex; flex-direction: column; gap: 10px; }
.guided-row-card {
  border: 1px solid var(--border); border-radius: 10px; padding: 10px 14px;
  display: flex; flex-direction: column; gap: 8px;
}
.guided-row-head { display: flex; align-items: baseline; gap: 8px; flex-wrap: wrap; }
.guided-row-fields { display: flex; gap: 16px; flex-wrap: wrap; }
.guided-field { display: flex; flex-direction: column; gap: 4px; min-width: 180px; flex: 1; }
.guided-pack-summary { display: flex; align-items: center; gap: 10px; font-size: 13px; color: var(--text-secondary); }
.guided-pack-edit { color: var(--td-brand-color, #0052d9); cursor: pointer; text-decoration: underline; }
.guided-pack-edit-fields { display: flex; gap: 16px; flex-wrap: wrap; }
.guided-summary-list { display: flex; flex-direction: column; gap: 6px; }
.guided-summary-item {
  display: flex; align-items: baseline; justify-content: space-between; gap: 12px;
  font-size: 13px; padding: 6px 0; border-bottom: 1px solid var(--border);
}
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
.preview-count { font-size: 12px; font-weight: 400; color: var(--text-muted); margin-left: 8px; }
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
