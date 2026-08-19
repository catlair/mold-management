<template>
  <!-- 本组件不渲染任何 DOM，仅作为列配置声明组件，把列配置注册到父级 ConfigurableVxeTable -->
  <template v-if="false"></template>
</template>

<script setup lang="ts">
import { computed, inject, useAttrs, useSlots, onMounted, type Ref } from 'vue'
import { tableDefinitionMap } from '../config/tableCatalog'
import { useTablePreferences } from '../composables/useTablePreferences'

interface TablePreferenceContext {
  tableId: Ref<string | undefined>
  data: Ref<any[]>
}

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

const props = withDefaults(defineProps<{
  tableId?: string
  columnId?: string
  sortable?: boolean
  filters?: Array<{ label: string; value: unknown }>
  filterMethod?: (params: any) => boolean
  resizable?: boolean
}>(), {
  sortable: false,
  filters: () => [],
  filterMethod: undefined,
  resizable: undefined,
})

const attrs = useAttrs()
const slots = useSlots()
const context = inject<TablePreferenceContext | null>('tablePreferenceContext', null)
const register = inject<((col: RegisteredColumn) => void) | null>('registerTableColumn', null)

const resolvedTableId = computed(() => props.tableId || context?.tableId.value || '')
const resolvedColumnId = computed(() => props.columnId || String(attrs.field || attrs.title || ''))
const resolvedField = computed(() => String(attrs.field || resolvedColumnId.value))
const { getColumnPreference } = useTablePreferences()

const isConfigured = computed(() => Boolean(resolvedTableId.value && tableDefinitionMap.has(resolvedTableId.value)))
const preference = computed(() => getColumnPreference(resolvedTableId.value, resolvedColumnId.value))
const visible = computed(() => !isConfigured.value || preference.value.visible !== false)
const columnSortable = computed(() => isConfigured.value ? preference.value.sortable : props.sortable)
// 列过滤能力已由父级 ConfigurableVxeTable 通过 tableFilters 处理，此处仅保留 sortable/可见性控制
const resolvedWidth = computed(() => preference.value.width ?? (typeof attrs.width === 'string' || typeof attrs.width === 'number' ? attrs.width : undefined))
const columnResizable = computed(() => {
  if (props.resizable !== undefined) return props.resizable
  return resolvedColumnId.value !== '操作'
})

// 生成 TDesign 列配置并注册到父级
function buildColumn(): RegisteredColumn | null {
  if (!visible.value) return null

  const field = resolvedField.value
  const title = String(attrs.title || field || '')
  const colKey = field || title

  const column: RegisteredColumn = {
    colKey,
    title,
    resizable: columnResizable.value,
  }

  if (resolvedWidth.value != null) column.width = resolvedWidth.value
  const minWidth = typeof attrs.minWidth === 'string' || typeof attrs.minWidth === 'number' ? attrs.minWidth : undefined
  if (minWidth != null) column.minWidth = String(minWidth)
  if (columnSortable.value) column.sortable = true
  const classNameStr = typeof attrs.className === 'string' ? attrs.className : ''
  if (attrs.fixed === 'right' || classNameStr.includes('operation-column')) {
    column.fixed = 'right'
  }
  if (classNameStr) column.className = classNameStr
  if (typeof attrs.headerClassName === 'string') column.thClassName = attrs.headerClassName

  // 单元格渲染：把 #default 插槽包装成 cell 函数（作用域 { row }）
  if (slots.default) {
    column.cell = ({ row }: any) => slots.default!({ row } as any)[0] ?? null
  }

  return column
}

onMounted(() => {
  const col = buildColumn()
  if (col) register?.(col)
})
</script>
