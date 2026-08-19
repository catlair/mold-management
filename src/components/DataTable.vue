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
      <span v-if="searchKeyword && filteredData.length !== data.length" class="dt-count">
        {{ filteredData.length }} / {{ data.length }} 条
      </span>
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
        :data="filteredData"
        :loading="loading"
        :bordered="false"
        :stripe="true"
        :hover="true"
        :resizable="true"
        :row-key="'id'"
        :columns="resolvedColumns"
        :cell-empty-content="'-'"
        :table-layout="'auto'"
        @column-resize-change="handleColumnResizeChange"
      >
        <template #empty>
          <div class="dt-empty" aria-live="polite">
            <t-icon name="file-off" class="dt-empty-icon" size="30px" />
            <span>{{ loading ? '正在加载数据' : (searchKeyword ? '无匹配结果' : '暂无数据') }}</span>
          </div>
        </template>
      </t-table>
    </div>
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
  freezeFirstColumn?: boolean
}>(), {
  tableId: '',
  freezeFirstColumn: false,
})

// 注意：provide 的是原始 data（不受搜索过滤影响），保证 ConfigurableTable 筛选选项稳定
provide('tablePreferenceContext', {
  tableId: toRef(props, 'tableId'),
  data: toRef(props, 'data'),
})

const wrapRef = ref<HTMLDivElement | null>(null)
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
const resolvedColumns = computed(() => registeredColumns.value)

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
    return false
  })
})

function onSearchInput() {
  // 本地过滤是 computed，无需额外处理；此函数留作扩展点（如未来加防抖）
}

// 数据变化时重置搜索（如切换页面/重新加载）
watch(() => props.data, () => {
  // 保持关键词但重新过滤（computed 自动响应）
})

// ─── 列宽拖拽 ────────────────────────────────────────
function handleColumnResizeChange(context: { columnsWidth: Record<string, number> }) {
  if (!props.tableId) return
  for (const [colKey, width] of Object.entries(context.columnsWidth)) {
    if (colKey === '操作') continue
    setColumnPreference(props.tableId, colKey, { width: Math.max(60, Math.round(width)) })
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
  const target = (e.target as HTMLElement).closest?.('.t-table__td, .t-table__th') as HTMLTableCellElement | null
  const idx = target ? target.cellIndex : null
  if (idx === lastColIdx) return
  lastColIdx = idx
  const root = wrapRef.value
  root?.querySelectorAll<HTMLElement>('.dt-col-hl').forEach(el => el.classList.remove('dt-col-hl'))
  if (idx == null || !root) return
  root.querySelectorAll<HTMLTableCellElement>('.t-table__tr > .t-table__td').forEach(t => {
    if (t.cellIndex === idx) t.classList.add('dt-col-hl')
  })
  root.querySelectorAll<HTMLTableCellElement>('.t-table__tr > .t-table__th').forEach(t => {
    if (t.cellIndex === idx) t.classList.add('dt-col-hl')
  })
}
function onWrapMouseLeave() {
  lastColIdx = null
  wrapRef.value?.querySelectorAll<HTMLElement>('.dt-col-hl').forEach(el => el.classList.remove('dt-col-hl'))
}

/**
 * 桌面应用兼容性修复（WebView2 / Edge 内核）：
 * TDesign Table 由 dt-wrap 承担纵横向滚动（t-table 不传 height，自然展开）
 * measure() 做兜底：flex 链异常时用视口估算高度，避免表格撑爆页面被裁
 */
function measure() {
  const wrap = wrapRef.value
  if (!wrap) return
  if (wrap.clientHeight > 60) return
  const h = Math.max(400, (typeof window !== 'undefined' ? window.innerHeight : 800) - 220)
  if (parseInt(wrap.style.height || '0') !== h) {
    wrap.style.height = h + 'px'
  }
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

.dt-wrap {
  overflow: auto;
  min-height: 0;
  width: 100%;
  flex: 1;
  overscroll-behavior: contain;
  scrollbar-gutter: stable both-edges;
  scrollbar-width: thin;
  scrollbar-color: var(--scrollbar-thumb) var(--scrollbar-track);
  border-radius: 9px;
  outline: none;
  transition: box-shadow 0.18s ease, background-color 0.18s ease;
}

.dt-wrap:focus-visible {
  box-shadow: 0 0 0 2px var(--focus-ring);
}
.dt-wrap :deep(.t-table) {
  width: max-content;
  min-width: 100%;
}
.dt-wrap :deep(.t-table__header th) {
  background: var(--surface-muted);
  color: var(--text-primary);
  font-weight: 600;
  font-size: 13px;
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

.dt-wrap :deep(.t-table__td) {
  padding-top: 10px;
  padding-bottom: 10px;
  white-space: normal;
  overflow-wrap: anywhere;
  word-break: break-word;
}

/* ── 列悬停高亮 ── */
.dt-wrap :deep(.dt-col-hl) {
  background: var(--col-hl-bg) !important;
}
.dt-wrap :deep(.t-table__th.dt-col-hl) {
  background: var(--col-hl-header-bg) !important;
}

@media (prefers-reduced-motion: reduce) {
  .dt-wrap,
  .dt-wrap :deep(.t-table__body tr) {
    transition: none;
  }
}
</style>
