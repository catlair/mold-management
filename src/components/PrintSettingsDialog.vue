<template>
  <t-dialog attach="body"
    :visible="modelValue"
    :header="mode === 'print' ? '打印设置' : '导出 PDF 设置'"
    width="min(92vw, 760px)"
    class="print-settings-dialog"
    @update:visible="emit('update:modelValue', $event)"
    @closed="resetDraft"
  >
    <div class="settings-layout">
      <section class="settings-columns">
        <div class="settings-section-title">
          <span>打印列</span>
          <div class="settings-actions">
            <t-button variant="text" theme="primary" size="small" @click="selectAll">全选</t-button>
            <t-button variant="text" size="small" @click="clearAll">清空</t-button>
          </div>
        </div>
        <t-checkbox-group v-model:value="draft.enabledFields" class="settings-column-list">
          <t-checkbox v-for="column in columns" :key="column.field" :value="column.field">
            <span class="column-label">{{ column.label }}</span>
            <span class="column-short">打印为「{{ column.shortLabel }}」</span>
          </t-checkbox>
        </t-checkbox-group>
      </section>

      <section class="settings-options">
        <div class="settings-section-title">版式选项</div>

        <div class="option-row">
          <span class="option-label" title="竖向 210 × 297mm / 横向 297 × 210mm">方向</span>
          <div class="option-control">
            <t-radio-group v-model:value="draft.portrait">
              <t-radio :value="true">竖向 A4</t-radio>
              <t-radio :value="false">横向 A4</t-radio>
            </t-radio-group>
          </div>
        </div>

        <div v-if="groupable" class="option-row">
          <span class="option-label" title="按客户分组：同客户尽量同页，组头显示客户名与条数">分组</span>
          <div class="option-control">
            <t-radio-group v-model:value="draft.groupMode">
              <t-radio value="none">普通分页</t-radio>
              <t-radio value="customer">按客户</t-radio>
            </t-radio-group>
          </div>
        </div>

        <div v-if="hasExternalIdColumn" class="option-row">
          <span class="option-label" title="简写：按客户去掉外部ID的公共前缀/后缀，保留可区分部分">外部ID</span>
          <div class="option-control">
            <t-switch v-model="draft.shortenExternalId" :label="['简写', '完整']" style="width: fit-content;" />
          </div>
        </div>

        <div class="option-row">
          <span class="option-label">字体</span>
          <div class="option-control">
            <t-select v-model="draft.fontFamily" size="small" class="font-select">
              <t-option v-for="font in FONT_FAMILY_OPTIONS" :key="font" :label="font" :value="font" />
            </t-select>
            <t-select v-model="draft.fontSize" size="small" class="font-size-select">
              <t-option v-for="size in FONT_SIZE_OPTIONS" :key="size" :label="`${size} pt`" :value="size" />
            </t-select>
          </div>
        </div>

        <div class="option-row">
          <span class="option-label" title="仅数据行交替着色，空白填充行保持白色">隔行色</span>
          <div class="option-control">
            <t-switch v-model="draft.striped" :label="['开', '关']" />
            <t-color-picker
              v-model="draft.stripeColor"
              size="small"
              :disabled="!draft.striped"
              :swatch-colors="STRIPE_COLOR_OPTIONS"
            />
            <span class="stripe-preview" :class="{ 'is-disabled': !draft.striped }">
              <i />
              <i :style="{ backgroundColor: draft.striped ? draft.stripeColor : '#ffffff' }" />
              <i />
            </span>
          </div>
        </div>

        <div class="option-row option-style">
          <span class="option-label">风格</span>
          <div class="option-control">
            <div class="style-picker">
              <button
                v-for="style in PRINT_STYLE_OPTIONS"
                :key="style.id"
                type="button"
                class="style-item"
                :class="{ 'is-active': draft.styleId === style.id }"
                @click="draft.styleId = style.id"
              >
                <span class="style-swatch" :style="{ background: style.headerCss }" />
                <span class="style-name">{{ style.name }}</span>
              </button>
            </div>
          </div>
        </div>
      </section>
    </div>

    <template #footer>
      <div class="dialog-footer">
        <t-button variant="text" @click="resetAll">恢复默认</t-button>
        <span class="footer-spacer" />
        <t-button @click="emit('update:modelValue', false)">取消</t-button>
        <t-button
          theme="primary"
          :disabled="!draft.enabledFields.length"
          @click="confirmSettings"
        >
          {{ mode === 'print' ? '打 印' : '导出 PDF' }}
        </t-button>
      </div>
    </template>
  </t-dialog>
</template>

<script setup lang="ts">
import { computed, reactive, watch } from 'vue'
import type { PrintColumn } from '../config/printColumns'
import {
  usePrintSettings,
  FONT_FAMILY_OPTIONS,
  FONT_SIZE_OPTIONS,
  PRINT_STYLE_OPTIONS,
  type PrintGroupMode,
} from '../composables/usePrintSettings'

const props = defineProps<{
  modelValue: boolean
  mode: 'print' | 'pdf'
  pageKey: string
  columns: PrintColumn[]
  /** 页面是否支持按客户分组（显示分组方式选项） */
  groupable?: boolean
}>()

const emit = defineEmits<{
  'update:modelValue': [value: boolean]
  confirm: []
}>()

const { getPageSettings, setEnabledFields, applyPrintSettings, resetPrintSettings } = usePrintSettings()
const STRIPE_COLOR_OPTIONS = ['#eef6ff', '#eef9f0', '#f3f4f6', '#fff7e6', '#f6efff']

interface DraftSettings {
  enabledFields: string[]
  portrait: boolean
  fontFamily: string
  fontSize: number
  styleId: string
  striped: boolean
  stripeColor: string
  groupMode: PrintGroupMode
  shortenExternalId: boolean
}

function buildDraft(): DraftSettings {
  return {
    enabledFields: [...getPageSettings(props.pageKey).enabledFields],
    portrait: getPageSettings(props.pageKey).portrait,
    fontFamily: getPageSettings(props.pageKey).fontFamily,
    fontSize: getPageSettings(props.pageKey).fontSize,
    styleId: getPageSettings(props.pageKey).styleId,
    striped: getPageSettings(props.pageKey).striped,
    stripeColor: getPageSettings(props.pageKey).stripeColor,
    groupMode: getPageSettings(props.pageKey).groupMode,
    shortenExternalId: getPageSettings(props.pageKey).shortenExternalId,
  }
}

/** 当前页面是否有「外部ID/备注」列（仅螺丝规格），决定是否显示外部ID简写开关 */
const hasExternalIdColumn = computed(() => props.columns.some(column => column.usesExternalId || column.field === 'externalIdRemark'))

const draft = reactive<DraftSettings>(buildDraft())

function resetDraft() {
  Object.assign(draft, buildDraft())
}

watch(() => props.modelValue, (opened) => {
  if (opened) resetDraft()
})

function selectAll() {
  draft.enabledFields = props.columns.map(column => column.field)
}

function clearAll() {
  draft.enabledFields = []
}

function resetAll() {
  resetPrintSettings(props.pageKey)
  resetDraft()
}

function confirmSettings() {
  setEnabledFields(props.pageKey, [...draft.enabledFields])
  applyPrintSettings(props.pageKey, {
    portrait: draft.portrait,
    fontFamily: draft.fontFamily,
    fontSize: draft.fontSize,
    styleId: draft.styleId,
    striped: draft.striped,
    stripeColor: draft.stripeColor,
    groupMode: draft.groupMode,
    shortenExternalId: draft.shortenExternalId,
  })
  emit('update:modelValue', false)
  emit('confirm')
}
</script>

<style scoped>
.print-settings-dialog :deep(.t-dialog__body) {
  padding-top: 14px;
}

.settings-layout {
  display: grid;
  grid-template-columns: minmax(0, 1fr) 240px;
  gap: 18px;
}

.settings-section-title {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 10px;
  color: var(--text-primary);
  font-size: 14px;
  font-weight: 600;
}

.settings-actions {
  display: flex;
  gap: 4px;
}

.settings-column-list {
  max-height: 340px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.settings-column-list :deep(.t-checkbox) {
  height: auto;
  margin-right: 0;
  padding: 4px 6px;
  border-radius: 6px;
  transition: background-color 140ms ease;
}
.settings-column-list :deep(.t-checkbox:hover) {
  background: var(--surface-hover);
}

.column-label {
  color: var(--text-primary);
  font-size: 13px;
}

.column-short {
  margin-left: 6px;
  color: var(--text-muted);
  font-size: 11px;
}

.settings-options {
  padding-left: 16px;
  border-left: 1px solid var(--border);
}

/* 横向表单行：标签固定宽度居左，控件水平排列，一行一个选项。
   长提示收进 label 的 title 悬停提示，避免竖向堆叠把右栏拉得又高又散。 */
.option-row {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 7px 0;
  min-height: 38px;
  box-sizing: border-box;
}

.option-row + .option-row {
  border-top: 1px dashed color-mix(in srgb, var(--border) 72%, transparent);
}

.option-label {
  flex: none;
  width: 52px;
  color: var(--text-secondary);
  font-size: 12px;
  font-weight: 600;
  cursor: default;
}

.option-control {
  flex: 1;
  min-width: 0;
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.font-select {
  width: 118px;
}

.font-size-select {
  width: 84px;
}

.stripe-preview {
  margin-left: auto;
  width: 82px;
  overflow: hidden;
  display: grid;
  grid-template-rows: repeat(3, 7px);
  border: 1px solid var(--border);
  border-radius: 4px;
  background: #fff;
}

.stripe-preview i {
  display: block;
  background: #fff;
}

.stripe-preview.is-disabled {
  opacity: 0.48;
}

.style-picker {
  display: flex;
  gap: 8px;
}

.style-item {
  flex: 1;
  padding: 6px 4px;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 5px;
  border: 1px solid var(--border);
  border-radius: 8px;
  background: var(--card-bg);
  cursor: pointer;
  transition: border-color 140ms ease, box-shadow 140ms ease;
}
.style-item:hover {
  border-color: var(--primary);
}
.style-item.is-active {
  border-color: var(--primary);
  box-shadow: 0 0 0 2px color-mix(in srgb, var(--primary) 18%, transparent);
}

.style-swatch {
  width: 100%;
  height: 26px;
  border-radius: 5px;
  border: 1px solid rgba(0, 0, 0, 0.08);
}

.style-name {
  color: var(--text-secondary);
  font-size: 11px;
}

.dialog-footer {
  display: flex;
  align-items: center;
  gap: 8px;
}

.footer-spacer {
  flex: 1;
}
</style>
