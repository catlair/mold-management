<template>
  <el-dialog
    :model-value="modelValue"
    :width="width"
    class="related-data-dialog"
    align-center
    append-to-body
    destroy-on-close
    @update:model-value="emit('update:modelValue', $event)"
  >
    <template #header>
      <div class="related-dialog-header">
        <div class="related-dialog-icon" aria-hidden="true">
          <el-icon><Connection /></el-icon>
        </div>
        <div class="related-dialog-heading">
          <h2>{{ title }}</h2>
          <p v-if="description">{{ description }}</p>
        </div>
      </div>
    </template>

    <div class="related-dialog-body">
      <div class="related-dialog-surface">
        <slot name="summary" />
        <slot />
      </div>
    </div>
  </el-dialog>
</template>

<script setup lang="ts">
import { Connection } from '@element-plus/icons-vue'

withDefaults(defineProps<{
  modelValue: boolean
  title: string
  description?: string
  width?: string
}>(), {
  description: '',
  width: 'min(860px, calc(100vw - 48px))',
})

const emit = defineEmits<{
  'update:modelValue': [value: boolean]
}>()
</script>

<style>
.related-data-dialog.el-dialog {
  max-width: calc(100vw - 32px);
  padding: 0;
  overflow: hidden;
  border: 1px solid var(--border);
  border-radius: 16px;
  background: var(--card-bg);
  box-shadow: 0 24px 64px rgba(15, 23, 42, 0.2), 0 6px 18px rgba(15, 23, 42, 0.08);
  /* 弹窗整体高度上限：数据多时 body 内部滚动，数据少时高度自适应紧凑 */
  max-height: min(72vh, 640px);
  display: flex;
  flex-direction: column;
}

.dark .related-data-dialog.el-dialog {
  box-shadow: 0 24px 64px rgba(0, 0, 0, 0.48), 0 6px 18px rgba(0, 0, 0, 0.24);
}

.related-data-dialog .el-dialog__header {
  margin: 0;
  padding: 14px 20px 12px;
  border-bottom: 1px solid var(--border);
  background: var(--card-bg);
}

.related-data-dialog .el-dialog__headerbtn {
  top: 14px;
  right: 14px;
  width: 30px;
  height: 30px;
  border-radius: 8px;
  transition: background-color 0.18s ease, color 0.18s ease, transform 0.18s ease;
}

.related-data-dialog .el-dialog__headerbtn:hover {
  background: var(--surface-hover);
}

.related-data-dialog .el-dialog__headerbtn:active {
  transform: scale(0.96);
}

.related-data-dialog .el-dialog__body {
  padding: 0;
  background: var(--surface-muted);
  flex: 1;
  min-height: 0;
  overflow: auto;
}

.related-dialog-header {
  display: flex;
  align-items: center;
  gap: 12px;
  padding-right: 42px;
}

.related-dialog-icon {
  width: 32px;
  height: 32px;
  flex: 0 0 32px;
  display: grid;
  place-items: center;
  color: var(--primary);
  background: var(--sidebar-active);
  border: 1px solid color-mix(in srgb, var(--primary) 20%, transparent);
  border-radius: 9px;
  font-size: 16px;
}

.related-dialog-heading {
  min-width: 0;
}

.related-dialog-heading h2 {
  margin: 0;
  color: var(--text-primary);
  font-size: 16px;
  line-height: 1.3;
  font-weight: 650;
  letter-spacing: 0.01em;
}

.related-dialog-heading p {
  margin: 2px 0 0;
  color: var(--text-muted);
  font-size: 12px;
  line-height: 1.4;
}

.related-dialog-body {
  padding: 12px 16px 16px;
  min-height: 100%;
  box-sizing: border-box;
}

.related-dialog-surface {
  min-width: 0;
  padding: 10px 12px;
  overflow: auto;
  background: var(--card-bg);
  border: 1px solid var(--border);
  border-radius: 12px;
  box-shadow: 0 1px 2px rgba(15, 23, 42, 0.04);
  scrollbar-width: thin;
  scrollbar-color: var(--scrollbar-thumb) var(--scrollbar-track);
}

.related-dialog-surface .vxe-table {
  border-radius: 8px;
}

.related-dialog-surface .vxe-table--render-default {
  min-width: 100%;
}

/* 弹窗内表格字号调大 */
.related-data-dialog .related-dialog-surface .vxe-table {
  font-size: 14px;
}

.related-data-dialog .related-dialog-surface .vxe-table .vxe-header--column,
.related-data-dialog .related-dialog-surface .vxe-table .vxe-body--column {
  font-size: 14px;
}

.related-data-dialog .related-dialog-surface .vxe-table .vxe-header--column .vxe-cell {
  padding: 0 8px;
}

.related-data-dialog .related-dialog-surface .vxe-table .vxe-body--row > td {
  padding-top: 2px;
  padding-bottom: 2px;
}

/* 表格表头：深蓝底白字粗体（与 Excel 导出配色一致） */
.related-data-dialog .related-dialog-surface .vxe-table .vxe-header--column,
.related-data-dialog .related-dialog-surface .vxe-table thead th.vxe-header-column {
  background-color: #2F5B9E !important;
  color: #FFFFFF !important;
  font-weight: 600;
  letter-spacing: 0.02em;
}

.related-data-dialog .related-dialog-surface .vxe-table .vxe-header--column .vxe-cell--title,
.related-data-dialog .related-dialog-surface .vxe-table thead th .vxe-cell-title {
  color: #FFFFFF !important;
}

.related-data-dialog .related-dialog-surface .vxe-table .vxe-header--column:hover,
.related-data-dialog .related-dialog-surface .vxe-table thead th.vxe-header-column:hover {
  background-color: #234A86 !important;
}

/* 数据行交替色（浅蓝） */
.related-data-dialog .related-dialog-surface .vxe-table .vxe-body--row.row--stripe > td,
.related-data-dialog .related-dialog-surface .vxe-table tbody tr.vxe-body-row.row--stripe > td {
  background-color: #F3F7FC !important;
}

/* 汇总条 */
.related-dialog-summary {
  display: flex;
  flex-wrap: wrap;
  gap: 12px 18px;
  padding: 4px 8px 14px;
  margin-bottom: 12px;
  border-bottom: 1px dashed var(--border);
  font-size: 13px;
  color: var(--text-muted);
}

.related-dialog-summary .summary-item {
  display: flex;
  align-items: center;
  gap: 6px;
}

.related-dialog-summary .summary-item .summary-label {
  color: var(--text-muted);
}

.related-dialog-summary .summary-item .summary-value {
  color: var(--text-primary);
  font-weight: 600;
}

.related-dialog-summary .summary-item .summary-value.is-empty {
  color: var(--text-muted);
  font-weight: 400;
  font-style: italic;
}

/* 空状态 */
.related-dialog-empty {
  padding: 36px 16px;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 6px;
  color: var(--text-muted);
  font-size: 13px;
}

.related-dialog-empty .empty-icon {
  width: 44px;
  height: 44px;
  display: grid;
  place-items: center;
  border-radius: 50%;
  background: var(--surface-hover);
  color: var(--text-muted);
  font-size: 22px;
  margin-bottom: 4px;
}

.related-dialog-empty .empty-title {
  color: var(--text-primary);
  font-weight: 600;
  font-size: 14px;
}

.related-dialog-surface::-webkit-scrollbar {
  width: 10px;
  height: 10px;
}

.related-dialog-surface::-webkit-scrollbar-track {
  background: var(--scrollbar-track);
  border-radius: 5px;
}

.related-dialog-surface::-webkit-scrollbar-thumb {
  background: var(--scrollbar-thumb);
  border: 2px solid var(--scrollbar-track);
  border-radius: 5px;
}

.related-dialog-empty {
  min-height: 160px;
  display: flex;
  align-items: center;
  justify-content: center;
  color: var(--text-muted);
  font-size: 13px;
}

@media (max-width: 720px) {
  .related-data-dialog .el-dialog__header {
    padding: 12px 14px 11px;
  }

  .related-dialog-body {
    padding: 10px 12px 14px;
  }

  .related-dialog-surface {
    padding: 8px 10px;
  }
}

@media (prefers-reduced-motion: reduce) {
  .related-data-dialog .el-dialog__headerbtn {
    transition: none;
  }
}
</style>
