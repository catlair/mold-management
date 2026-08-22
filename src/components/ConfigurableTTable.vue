<template>
  <t-table
    ref="tableRef"
    class="ctt-table"
    :data="displayData"
    :columns="resolvedColumns"
    :row-key="'id'"
    :loading="loading"
    :bordered="bordered"
    :stripe="stripe"
    :hover="hover"
    :resizable="resizable"
    :table-layout="'fixed'"
    :cell-empty-content="'-'"
    :size="size"
    :class="className"
    :empty="emptyText"
    @column-resize-change="onColumnResizeChange"
    @change="onTableChange"
    @filter-change="onFilterChange"
  >
    <template #empty>
      <slot name="empty">
        <span>{{ emptyText }}</span>
      </slot>
    </template>
  </t-table>
  <!-- 关键：必须在 <t-table> 外面渲染子 ConfigurableTable。
       TDesign TBaseTable 不渲染其 default slot（用 columns prop），
       放里面会导致子组件永远不实例化，onMounted 不触发，列注册不上。 -->
  <slot />
</template>

<script setup lang="ts">
import { ref, computed, provide, toRef, nextTick } from 'vue'
import { useTablePreferences } from '../composables/useTablePreferences'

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
  // TDesign 排序：sorter=true 时表头出现排序按钮，点击触发 @change（容器本地排序）
  sorter?: boolean
  // TDesign 筛选控件配置：{ type, list }，点击表头筛选图标弹出选项
  filter?: {
    type?: 'single' | 'multiple' | 'input'
    list: Array<{ label: string; value: unknown }>
    showConfirmAndReset?: boolean
  }
  // 筛选判定函数（视图通过 :filter-method 传入），容器在 @filter-change 时调用
  filterMethod?: (params: { value: unknown; row: any; column?: { colKey?: string; field?: string } }) => boolean
  fixed?: string
  className?: string
  thClassName?: string
  align?: string
  // TDesign TNode 签名：(h, props) => returnValue
  cell?: (h: any, params: any) => any
  resizable?: boolean
}

const registeredColumns = ref<RegisteredColumn[]>([])

// upsert：同 colKey 已存在时替换（ConfigurableTable 的 filter.list 随异步数据更新时会重新注册新对象，
// 替换旧列引用 → resolvedColumns 重建 → TDesign 拿到含最新 filter 的列），避免 TDesign 不响应列对象深层突变。
function registerColumn(col: RegisteredColumn) {
  const idx = registeredColumns.value.findIndex(item => item.colKey === col.colKey)
  if (idx >= 0) {
    registeredColumns.value[idx] = col
  } else {
    registeredColumns.value.push(col)
  }
}

provide('registerTableColumn', registerColumn)
provide('tablePreferenceContext', {
  tableId: toRef(props, 'tableId'),
  data: toRef(props, 'data'),
})

// 注意：必须返回新数组引用（[...]），否则子组件 onMounted 里 push 同一个数组
// 不会让 computed 失效，t-table 会一直拿到空 columns 导致表格不渲染。
const resolvedColumns = computed(() => [...registeredColumns.value])

// ─── 本地排序 + 列筛选（TDesign 原生控件，容器本地处理受控数据）──────────
const sortState = ref<{ sortBy?: string; descending?: boolean }>({})
const filterValue = ref<Record<string, unknown>>({})

/** 生成最终显示数据：列筛选 → 排序 */
const displayData = computed(() => {
  let rows = props.data
  const filterKeys = Object.keys(filterValue.value).filter(key => {
    const v = filterValue.value[key]
    // 未设置、空串、null、空数组都视为"无筛选"（多选重置后 TDesign 会传空数组）
    if (v === undefined || v === '' || v === null) return false
    if (Array.isArray(v) && v.length === 0) return false
    return true
  })
  if (filterKeys.length) {
    rows = rows.filter(row => {
      for (const key of filterKeys) {
        const value = filterValue.value[key]
        const col = registeredColumns.value.find(item => item.colKey === key)
        let ok: boolean
        if (col?.filterMethod) {
          ok = col.filterMethod({ value, row, column: { colKey: key } })
        } else if (Array.isArray(value)) {
          ok = value.some(v => row?.[key] === v)
        } else {
          ok = row?.[key] === value
        }
        if (!ok) return false
      }
      return true
    })
  }
  const { sortBy, descending } = sortState.value
  if (sortBy) {
    rows = [...rows].sort((a, b) => {
      const va = a?.[sortBy]
      const vb = b?.[sortBy]
      let cmp = 0
      if (typeof va === 'number' && typeof vb === 'number') {
        cmp = va - vb
      } else {
        cmp = String(va ?? '').localeCompare(String(vb ?? ''), 'zh-Hans-CN', { numeric: true })
      }
      return descending ? -cmp : cmp
    })
  }
  return rows
})

function onTableChange(change: { sorter?: { sortBy?: string; descending?: boolean } }) {
  sortState.value = { ...(change.sorter || {}) }
}

function onFilterChange(value: Record<string, unknown>) {
  filterValue.value = { ...value }
}

function onColumnResizeChange(context: { columnsWidth: Record<string, number> }) {
  if (!props.tableId) return
  for (const [colKey, width] of Object.entries(context.columnsWidth)) {
    if (colKey === '操作') continue
    setColumnPreference(props.tableId, colKey, { width: Math.max(60, Math.round(width)) })
  }
  nextTick(() => window.dispatchEvent(new Event('resize')))
}

defineExpose({ tableRef, resolvedColumns })
</script>
<style scoped>
/* 表头/内容统一居中（与 DataTable 的 dt-wrap 规则一致；本组件常脱离 dt-wrap 单独使用，
   如各页面「入库/领用记录」tab 的记录表，需自带居中规则）。
   可排序列表头内容是 flex（TDesign 默认 space-around/space-between），text-align 无效，需同时 flex 居中。 */
.ctt-table :deep(.t-table__header th) {
  text-align: center;
}
.ctt-table :deep(.t-table__header .t-table__cell--sortable),
.ctt-table :deep(.t-table__header .t-table__cell--filterable) {
  justify-content: center;
}
.ctt-table :deep(.t-table__header .t-table__cell--sortable .t-table__cell--title) {
  justify-content: center;
}
.ctt-table :deep(.t-table__body td) {
  text-align: center;
}
</style>
