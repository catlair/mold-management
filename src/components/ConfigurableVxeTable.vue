<template>
  <t-table
    ref="tableRef"
    :data="data"
    :columns="resolvedColumns"
    :row-key="'id'"
    :loading="loading"
    :bordered="bordered"
    :stripe="stripe"
    :hover="hover"
    :resizable="resizable"
    :table-layout="'auto'"
    :cell-empty-content="'-'"
    :size="size"
    :class="className"
    :empty="emptyText"
    @column-resize-change="onColumnResizeChange"
  >
    <template #empty>
      <slot name="empty">
        <span>{{ emptyText }}</span>
      </slot>
    </template>
  </t-table>
</template>

<script setup lang="ts">
import { ref, computed, provide, toRef, onMounted, nextTick } from 'vue'
import { resolveColumnResize, useTablePreferences } from '../composables/useTablePreferences'

const props = withDefaults(defineProps<{
  tableId?: string
  data: any[]
  loading?: boolean
  bordered?: boolean
  stripe?: boolean
  hover?: boolean
  resizable?: boolean
  size?: 'small' | 'medium' | 'large'
  className?: string
  emptyText?: string
}>(), {
  tableId: '',
  data: () => [],
  loading: false,
  bordered: false,
  stripe: false,
  hover: true,
  resizable: true,
  size: 'medium',
  className: '',
  emptyText: '暂无数据',
})

const tableRef = ref<any>(null)
const { setColumnPreference } = useTablePreferences()

// 收集子 ConfigurableTable 注册的列配置（TDesign 格式）
interface RegisteredColumn {
  colKey: string
  title: string
  width?: string | number
  minWidth?: string | number
  sortable?: boolean | Function
  fixed?: string
  className?: string
  thClassName?: string
  cell?: (params: any) => any
  resizable?: boolean
}

const registeredColumns = ref<RegisteredColumn[]>([])

function registerColumn(col: RegisteredColumn) {
  registeredColumns.value.push(col)
}

provide('registerTableColumn', registerColumn)
provide('tablePreferenceContext', {
  tableId: toRef(props, 'tableId'),
  data: toRef(props, 'data'),
})

const resolvedColumns = computed(() => registeredColumns.value)

function onColumnResizeChange(context: { columnsWidth: Record<string, number> }) {
  if (!props.tableId) return
  for (const [colKey, width] of Object.entries(context.columnsWidth)) {
    if (colKey === '操作') continue
    setColumnPreference(props.tableId, colKey, { width: Math.max(60, Math.round(width)) })
  }
  nextTick(() => window.dispatchEvent(new Event('resize')))
}

defineExpose({ tableRef, resolvedColumns })

onMounted(() => {
  // 兼容旧版调用 recalculate（部分视图仍引用）
  ;(tableRef.value as any)?.refreshTable?.()
})
</script>
