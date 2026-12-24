<template>
  <div class="dt-container">
    <div v-if="!hideSearch" class="dt-toolbar">
      <t-input
        v-model="searchKeyword"
        placeholder="筛选当前表格..."
        clearable
        size="small"
        class="dt-search-input"
        @change="onSearchInput"
      >
        <template #prefix-icon><t-icon name="search" /></template>
      </t-input>
      <span class="dt-count">{{ displayData.length }} / {{ data.length }} 条</span>
    </div>
    <div
      ref="wrapRef"
      class="dt-wrap"
      role="region"
      aria-label="数据表格，可使用方向键滚动"
      tabindex="0"
      @mousemove="onWrapMouseMove"
      @mouseleave="onWrapMouseLeave"
    >
      <t-table
        ref="tableRef"
        :data="displayData"
        :loading="loading"
        :bordered="false"
        :stripe="true"
        :hover="true"
        :resizable="true"
        :row-key="rowKey"
        :columns="resolvedColumns"
        :cell-empty-content="'-'"
        :table-layout="'fixed'"
        :height="wrapHeight || undefined"
        :row-class-name="rowClassName"
        :row-attributes="rowAttributes"
        @column-resize-change="handleColumnResizeChange"
        @change="onTableChange"
        @filter-change="onFilterChange"
      >
        <template #empty>
          <div class="dt-empty" aria-live="polite">
            <t-icon name="file-blocked" class="dt-empty-icon" size="30px" />
            <span>{{ loading ? '正在加载数据' : (searchKeyword ? '无匹配结果' : '暂无数据') }}</span>
          </div>
        </template>
      </t-table>
    </div>
    <!-- 关键：渲染子 ConfigurableTable（声明式列配置）触发其 onMounted 注册列 -->
    <slot />
  </div>
</template>

<script setup lang="ts">
import { ref, computed, onMounted, onUnmounted, nextTick, provide, toRef, watch } from 'vue'
import { useTablePreferences } from '../composables/useTablePreferences'
import { useColumnHighlight } from '../composables/useColumnHighlight'

const props = withDefaults(defineProps<{
  tableId?: string
  data: any[]
  loading?: boolean
  hideSearch?: boolean
  // 全局搜索跳转定位：命中行渲染高亮 class（精确到行，不依赖 DOM 选择器/索引）
  highlightId?: string
  /** 自定义补充匹配：常规字段归一化包含未命中时调用（如冲头名简写↔全写兼容，40p 命中 JMP M40）。返回 true 视为命中。 */
  customMatch?: (row: Record<string, unknown>, nkw: string) => boolean
  /** 行 key 字段名（默认 id）。展开/扁平视图里一行可能对应多条明细时用自定义唯一键。 */
  rowKey?: string
}>(), {
  tableId: '',
  rowKey: 'id',
})

// 目标行高亮：全局搜索跳转定位用（TDesign 行 props 函数接收 {row, rowIndex}）
function rowClassName(params: any): string {
  const row = params?.row ?? params
  return props.highlightId && String(row?.id) === String(props.highlightId) ? 'row-highlight' : ''
}

// 每行带 data-id，供全局搜索跳转精确匹配（不依赖 class/索引）
function rowAttributes(params: any): Record<string, string> {
  const row = params?.row ?? params
  return { 'data-id': String(row?.id ?? '') }
}

// 注意：provide 的是原始 data（不受搜索过滤影响），保证 ConfigurableTable 筛选选项稳定
provide('tablePreferenceContext', {
  tableId: toRef(props, 'tableId'),
  data: toRef(props, 'data'),
})

const wrapRef = ref<HTMLDivElement | null>(null)
const wrapHeight = ref(0)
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
// 注意：必须返回新数组引用（[...]），否则子组件 onMounted 里 push 同一个数组
// 不会让 computed 失效，t-table 会一直拿到空 columns 导致表格不渲染。
const resolvedColumns = computed(() => [...registeredColumns.value])

// ─── 本地搜索 ────────────────────────────────────────
const searchKeyword = defineModel<string>('search', { default: '' })

/** 归一化：小写 + 规格分隔符统一（*、×、x、X 互相匹配，如 M3-24*8 / M3-24x8 / M3-24×8） */
function normalizeStr(s: string): string {
  return s.toLowerCase().replace(/\s*[xX×*]\s*/g, 'x')
}

/** 过滤后的数据：搜索所有非内部字段（_ 开头的字段跳过） */
const filteredData = computed(() => {
  const kw = searchKeyword.value.trim()
  if (!kw) return props.data
  const nkw = normalizeStr(kw)
  return props.data.filter(row => {
    if (!row || typeof row !== 'object') return false
    for (const key in row) {
      if (key.startsWith('_')) continue
      const val = row[key]
      if (val == null || val === '') continue
      // 数组（如 punch/die 关联）扁平化为字符串再匹配
      const str = Array.isArray(val) ? val.join(', ') : String(val)
      if (normalizeStr(str).includes(nkw)) return true
    }
    // 常规字段未命中时走调用方自定义匹配（默认无）
    return props.customMatch ? props.customMatch(row, nkw) : false
  })
})

function onSearchInput() {
  // 本地过滤是 computed，无需额外处理；此函数留作扩展点（如未来加防抖）
}

// 数据变化时重置搜索（如切换页面/重新加载）
watch(() => props.data, () => {
  // 保持关键词但重新过滤（computed 自动响应）
})

// ─── 本地排序 + 列筛选（TDesign 原生控件，容器本地处理受控数据）──────────
const sortState = ref<{ sortBy?: string; descending?: boolean }>({})
const filterValue = ref<Record<string, unknown>>({})

/** 生成最终显示数据：搜索过滤 → 列筛选 → 排序 */
const displayData = computed(() => {
  let rows = filteredData.value
  // 列筛选：按每列 filterValue 判定。多选时 value 为数组，命中任一值即通过；
  // 默认精确匹配，有 filterMethod 用 filterMethod。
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
  // 排序：sortBy 有值且列 sorter 开启时本地排序（数字优先，其次字符串）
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

// ─── 列宽拖拽 ────────────────────────────────────────
function handleColumnResizeChange(context: { columnsWidth: Record<string, number> }) {
  if (!props.tableId) return
  for (const [colKey, width] of Object.entries(context.columnsWidth)) {
    if (colKey === '操作') continue
    // 与 useTablePreferences 一致：列宽钳制在 [60, 4000]，杜绝拖拽写出几十万 px 把表格撑爆
    setColumnPreference(props.tableId, colKey, { width: Math.max(60, Math.min(4000, Math.round(width))) })
  }
  nextTick(() => window.dispatchEvent(new Event('resize')))
}

defineExpose({ tableRef, searchKeyword })

// ─── 列悬停高亮（TDesign Table 单元格 mousemove 委托）───
// 全局开关（Settings 页可配置）
const { enabled: columnHighlightEnabled } = useColumnHighlight()
let lastColIdx: number | null = null
function onWrapMouseMove(e: MouseEvent) {
  if (!columnHighlightEnabled.value) return
  // TDesign 表格用原生 <table>/<tbody>/<tr>/<td>/<th>，无 .t-table__tr 自定义类
  const target = (e.target as HTMLElement).closest?.('td, th') as HTMLTableCellElement | null
  const idx = target ? target.cellIndex : null
  if (idx === lastColIdx) return
  lastColIdx = idx
  const root = wrapRef.value
  root?.querySelectorAll<HTMLElement>('.dt-col-hl').forEach(el => el.classList.remove('dt-col-hl'))
  if (idx == null || !root) return
  root.querySelectorAll<HTMLTableCellElement>('tr > td').forEach(t => {
    if (t.cellIndex === idx) t.classList.add('dt-col-hl')
  })
  root.querySelectorAll<HTMLTableCellElement>('tr > th').forEach(t => {
    if (t.cellIndex === idx) t.classList.add('dt-col-hl')
  })
}
function onWrapMouseLeave() {
  lastColIdx = null
  wrapRef.value?.querySelectorAll<HTMLElement>('.dt-col-hl').forEach(el => el.classList.remove('dt-col-hl'))
}

/**
 * 让 t-table 撑满滚动容器高度：把 dt-wrap 的实时高度同步给 t-table 的 height 属性，
 * 开启 TDesign 自带的内部滚动（表头固定），行少时表格区域被背景填满、行多时表体内滚动，
 * 不再在表格下方留下 dt-wrap 的空白滚动空间。
 */
function measure() {
  const wrap = wrapRef.value
  if (!wrap) return
  const h = wrap.clientHeight
  if (h > 0 && h !== wrapHeight.value) wrapHeight.value = h
}

let observer: ResizeObserver | null = null
onMounted(() => {
  requestAnimationFrame(() => measure())
  observer = new ResizeObserver(() => measure())
  if (wrapRef.value) observer.observe(wrapRef.value)
})
onUnmounted(() => { observer?.disconnect() })
</script>

<style scoped>
.dt-container {
  display: flex;
  flex-direction: column;
  flex: 1;
  min-height: 0;
  width: 100%;
  gap: 8px;
}

.dt-toolbar {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
  flex-shrink: 0;
  padding: 0 2px;
}

.dt-search-input {
  width: 240px;
  max-width: 40%;
}

.dt-count {
  font-size: 12px;
  color: var(--text-muted);
  white-space: nowrap;
}

/* TDesign 内部 .t-table__content 的横向滚动条：加粗到 10px，避免底部太细看不见 */
.dt-wrap :deep(.t-table__content::-webkit-scrollbar) {
  height: 10px;
}
.dt-wrap :deep(.t-table__content::-webkit-scrollbar-thumb) {
  background: var(--scrollbar-thumb, #c1c5cb);
  border-radius: 5px;
}
.dt-wrap :deep(.t-table__content::-webkit-scrollbar-track) {
  background: var(--scrollbar-track, #f1f2f4);
}

/* 隐藏 TDesign 表格内的全宽"搜索 X，找到 N 条结果 清空筛选"结果行：
   筛选下拉已提供"重置/确认"按钮（showConfirmAndReset），该行在表格横向溢出时要拖滚动条才能看到，故移除 */
.dt-wrap :deep(.t-table__first-full-row) {
  display: none;
}

.dt-wrap {
  /* 关键：横向滚动交给 TDesign 内部的 .t-table__content（固定列 sticky 相对它定位）。
     若 dt-wrap 也横向滚动会抢走滚动 → .t-table__content 自身不溢出 → 固定列失效。 */
  overflow-x: hidden;
  overflow-y: auto;
  min-height: 0;
  width: 100%;
  flex: 1;
  overscroll-behavior: contain;
  scrollbar-gutter: stable;
  scrollbar-width: thin;
  scrollbar-color: var(--scrollbar-thumb) var(--scrollbar-track);
  border-radius: 9px;
  outline: none;
  transition: box-shadow 0.18s ease, background-color 0.18s ease;
}

.dt-wrap:focus-visible {
  box-shadow: 0 0 0 2px var(--focus-ring);
}
.dt-wrap :deep(.t-table__content > table) {
  /* table-layout: fixed 让各列宽度严格取设定的 width（不被超长内容撑爆）。
     width: 100% + min-width: max-content：列少时表格填满容器（消除右侧空白），
     列多时至少撑到内容宽度 → 在 .t-table__content 内横向溢出 → TDesign 生成固定列并 sticky。
     注意 .t-table__content 才是横向滚动容器（TDesign index.css:734 overflow:auto），dt-wrap 不能横向滚动。 */
  table-layout: fixed;
  width: 100%;
  min-width: max-content;
}
.dt-wrap :deep(.t-table__header th) {
  background: var(--surface-muted);
  color: var(--text-primary);
  font-weight: 600;
  font-size: 13px;
  letter-spacing: 0.02em;
  border-bottom: 1px solid var(--border);
}
/* TDesign 默认表格无边框，迁移后用户期望看到横竖分隔线（EP 风格），覆盖加：横线 border-bottom、竖线 border-right + collapse */
.dt-wrap :deep(.t-table__content > table) {
  border-collapse: collapse;
  border-spacing: 0;
}
.dt-wrap :deep(.t-table__body td),
.dt-wrap :deep(.t-table__header th) {
  border-bottom: 1px solid var(--border);
  border-right: 1px solid var(--border);
}
/* 最后一列无右竖线（贴边） */
.dt-wrap :deep(.t-table__body td:last-child),
.dt-wrap :deep(.t-table__header th:last-child) {
  border-right: 0;
}
/* 表头与首行无上边框（避免与卡片边框冲突） */
.dt-wrap :deep(.t-table__header th) {
  border-top: 0;
}
.dt-wrap::-webkit-scrollbar {
  width: 12px;
  height: 12px;
}
.dt-wrap::-webkit-scrollbar-track {
  background: var(--scrollbar-track);
  border-radius: 6px;
}
.dt-wrap::-webkit-scrollbar-thumb {
  background: var(--scrollbar-thumb);
  border-radius: 6px;
  border: 2px solid var(--scrollbar-track);
}
.dt-wrap::-webkit-scrollbar-thumb:hover {
  background: var(--scrollbar-thumb-hover);
}
.dt-wrap::-webkit-scrollbar-thumb:active {
  background: var(--text-secondary);
}

.dt-empty {
  min-height: 180px;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 10px;
  color: var(--text-muted);
  font-size: 13px;
}

.dt-empty-icon {
  opacity: 0.72;
}

.dt-wrap :deep(.t-table__body tr) {
  transition: background-color 0.14s ease;
}
/* 斑马纹覆盖：用项目 el 风格更淡的 --table-stripe-bg（替代 TDesign 默认 #f5f6f7）。
   注意：TDesign 斑马纹类名是 t-table--striped（非 --stripe），且背景作用在 td 上。 */
.dt-wrap :deep(.t-table--striped tbody tr:nth-child(even) td) {
  background: var(--table-stripe-bg);
}

.dt-wrap :deep(.t-table__body td) {
  padding-top: 10px;
  padding-bottom: 10px;
  white-space: normal;
  overflow-wrap: anywhere;
  word-break: break-word;
  text-align: center;
}
/* 表头也居中（除非列配置了 align 内联样式覆盖） */
.dt-wrap :deep(.t-table__header th) {
  text-align: center;
}
/* 可排序/筛选表头内容是 flex（TDesign 默认 space-around/space-between），
   text-align 对其无效，需 flex 居中，否则排序箭头把标题挤偏 */
.dt-wrap :deep(.t-table__header .t-table__cell--sortable),
.dt-wrap :deep(.t-table__header .t-table__cell--filterable) {
  justify-content: center;
}
.dt-wrap :deep(.t-table__header .t-table__cell--sortable .t-table__cell--title) {
  justify-content: center;
}

/* ── 行悬停高亮：带蓝调浅灰，与斑马纹、列高亮三者可分辨 ──
   TDesign 的 hover 背景作用在 td 上（tr:hover 的 background 会被 td 盖住），
   故对 td 应用。注意：本规则需在列高亮之前定义，列高亮（后写）才优先。 */
.dt-wrap :deep(.t-table__body td) {
  transition: background-color 140ms ease;
}
.dt-wrap :deep(tbody tr:hover td) {
  background: var(--row-hl-bg) !important;
}
/* ── 列悬停高亮：.t-table td.dt-col-hl 特异性(0,4,1)高于行悬停(0,3,3)，保证列高亮优先 ── */
.dt-wrap :deep(.t-table td.dt-col-hl) {
  background: var(--col-hl-bg) !important;
}
.dt-wrap :deep(.t-table th.dt-col-hl) {
  background: var(--col-hl-header-bg) !important;
}

@media (prefers-reduced-motion: reduce) {
  .dt-wrap,
  .dt-wrap :deep(.t-table__body tr) {
    transition: none;
  }
}
</style>
