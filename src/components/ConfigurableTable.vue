<template>
  <!-- 本组件不渲染任何 DOM，仅作为列配置声明组件，把列配置注册到父级表格容器（DataTable / 带列注册的 t-table 容器） -->
  <template v-if="false"></template>
</template>

<script setup lang="ts">
import { computed, inject, useAttrs, useSlots, watch, type Ref } from 'vue'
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
  // TDesign 排序：sorter 为 true 时显示排序按钮并启用本地排序（容器监听 @change 处理）
  sorter?: boolean
  // TDesign 筛选控件配置：{ type, list }，点击表头筛选图标弹出选项
  filter?: {
    type?: 'single' | 'multiple' | 'input'
    list: Array<{ label: string; value: unknown }>
    showConfirmAndReset?: boolean
  }
  // 筛选判定函数（视图通过 :filter-method 传入），由容器在 @filter-change 时调用
  filterMethod?: (params: { value: unknown; row: any; column?: { colKey?: string; field?: string } }) => boolean
  fixed?: string
  className?: string
  thClassName?: string
  align?: string
  // TDesign TNode 签名：(h, props) => returnValue
  cell?: (h: any, params: any) => any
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
// Vue 3 中未知属性保持原始连字符形式（min-width / class-name），需兼容两种写法：
// 优先按原样查找，再尝试 camelCase ↔ kebab-case 转换
const attr = (key: string): unknown => {
  if (attrs[key] !== undefined) return attrs[key]
  const kebab = key.replace(/([A-Z])/g, (_, c: string) => '-' + c.toLowerCase())
  if (attrs[kebab] !== undefined) return attrs[kebab]
  const camel = key.replace(/-([a-z])/g, (_, c: string) => c.toUpperCase())
  return attrs[camel]
}
const attrStr = (key: string): string => {
  const value = attr(key)
  return value == null ? '' : String(value)
}
const resolvedColumnId = computed(() => props.columnId || attrStr('field') || attrStr('title'))
const resolvedField = computed(() => attrStr('field') || resolvedColumnId.value)
const { getColumnPreference } = useTablePreferences()

const isConfigured = computed(() => Boolean(resolvedTableId.value && tableDefinitionMap.has(resolvedTableId.value)))
const preference = computed(() => getColumnPreference(resolvedTableId.value, resolvedColumnId.value))
const visible = computed(() => !isConfigured.value || preference.value.visible !== false)
const columnSortable = computed(() => isConfigured.value ? preference.value.sortable : props.sortable)
// 筛选能力：偏好中 filterable 为 false 时不生成筛选控件；
// list 依赖异步数据，由下方 watch 在 props.filters 变化时就地更新已注册列的 filter
const columnFilterable = computed(() => (isConfigured.value ? preference.value.filterable : true))
const resolvedWidth = computed<string | number | undefined>(() => {
  const width = attr('width')
  const pref = preference.value.width
  // 渲染层最终兜底：任何来源（模板属性 / 偏好存储）的非法宽度都被钳制在 [60, 4000]，
  // 彻底杜绝脏数据把表格撑爆（如某次拖拽写出的几十万 px）。
  const clamp = (w: unknown): number | undefined => {
    if (w == null) return undefined
    const n = Number(w)
    if (!Number.isFinite(n) || n < 60 || n > 4000) return undefined
    return Math.round(n)
  }
  const resolved = clamp(pref) ?? clamp(width)
  return resolved
})
const columnResizable = computed(() => {
  if (props.resizable !== undefined) return props.resizable
  return resolvedColumnId.value !== '操作'
})

// 生成 TDesign 列配置并注册到父级
function buildColumn(): RegisteredColumn | null {
  if (!visible.value) return null

  const field = resolvedField.value
  const title = attrStr('title') || field || ''
  const colKey = field || title

  const column: RegisteredColumn = {
    colKey,
    title,
    resizable: columnResizable.value,
  }

  if (resolvedWidth.value != null) column.width = resolvedWidth.value
  const minWidth = attr('minWidth')
  if (typeof minWidth === 'string' || typeof minWidth === 'number') column.minWidth = String(minWidth)
  // TDesign 排序/筛选：sorter=true 让表头出现排序按钮，filter 让表头出现筛选漏斗图标
  if (columnSortable.value) column.sorter = true
  if (columnFilterable.value) {
    // 多选（type:'multiple'）+ 下拉内显示"重置/确认"按钮（showConfirmAndReset），
    // 替代 TDesign 表格里的全宽"清空筛选"结果行（表格太宽时要拖滚动条才看得到）
    column.filter = { type: 'multiple', list: props.filters, showConfirmAndReset: true }
    column.filterMethod = props.filterMethod
  }
  const align = attrStr('align')
  if (align) column.align = align
  const classNameStr = attrStr('className')
  const headerClassName = attrStr('headerClassName')
  // TDesign 原生固定列：操作列通过 class-name="operation-column" 标记，启用 fixed='right'
  if (attr('fixed') === 'right' || classNameStr.includes('operation-column')) {
    column.fixed = 'right'
  }
  if (classNameStr) column.className = classNameStr
  if (headerClassName) column.thClassName = headerClassName

  // 单元格渲染：把 #default 插槽包装成 cell 函数。
  // TDesign TNode 签名是 (h, props)，cell 第一个参数是 h（render 函数），第二个才是行参数。
  if (slots.default) {
    column.cell = (h: any, params: any) => {
      const vnodes = slots.default!({
        row: params?.row,
        rowIndex: params?.rowIndex,
        colIndex: params?.colIndex,
        col: params?.col,
      } as any)
      // 操作列：将按钮包进 inline-flex 容器实现横排
      if (classNameStr.includes('operation-column')) {
        return h('div', { style: 'display:inline-flex;align-items:center;gap:6px' }, vnodes)
      }
      return vnodes
    }
  }

  return column
}

// 注册列：用 watch 精确监听 props.filters / columnFilterable / 宽度，变化时重建整个列对象并 upsert 到容器。
// 容器按 colKey 替换旧列引用，resolvedColumns 重建，TDesign 才能拿到含最新 filter.list 的列
// （直接 mutate 列对象不会触发 TDesign 重渲染，导致异步数据到达后筛选下拉仍为空）。
// 宽度也需监听：如「操作列」宽度随 allowDelete 异步加载变化（不显示删除按钮时收窄），
// 首次注册时的宽度不会自动更新。
// 注意：必须用 watch 而非 watchEffect —— watchEffect 会隐式收集所有依赖（含 buildColumn 内部
// 读取的响应式值），而 register() 会更新容器 resolvedColumns，形成"重渲染→重跑→再注册"无限递归。
watch(
  () => [columnFilterable.value, props.filters, resolvedWidth.value] as const,
  () => {
    const col = buildColumn()
    if (col) register?.(col)
  },
  { immediate: true },
)

// 组件卸载时无需清理：列注册由容器持有，容器随组件一起销毁。
</script>
