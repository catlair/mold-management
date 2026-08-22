<template>
  <div class="page-container">
    <t-card>
      <template #header>
        <div class="card-header">
          <t-icon name="view-list" />
          <span>操作日志</span>
          <div class="header-right">
            <t-button :loading="loading" variant="outline" @click="loadLogs">
              <template #icon><t-icon name="refresh" /></template>
              刷新
            </t-button>
            <t-button theme="danger" variant="outline" :disabled="!total" @click="handleClear">
              <template #icon><t-icon name="delete" /></template>
              清空日志
            </t-button>
          </div>
        </div>
      </template>

      <div class="log-toolbar">
        <t-select v-model="filters.operation" placeholder="操作类型" clearable style="width: 140px" @change="applyFilters">
          <t-option label="新增" value="add" />
          <t-option label="修改" value="update" />
          <t-option label="删除" value="delete" />
          <t-option label="导入" value="import" />
        </t-select>
        <t-select v-model="filters.tableName" placeholder="对象" clearable filterable style="width: 200px" @change="applyFilters">
          <t-option v-for="name in tableOptions" :key="name" :label="name" :value="name" />
        </t-select>
        <t-select v-model="filters.platform" placeholder="平台" clearable filterable style="width: 140px" @change="applyFilters">
          <t-option v-for="p in platformOptions" :key="p" :label="p" :value="p" />
        </t-select>
        <t-select v-model="filters.user" placeholder="操作人" clearable filterable style="width: 160px" @change="applyFilters">
          <t-option v-for="u in userOptions" :key="u" :label="u" :value="u" />
        </t-select>
        <t-input
          v-model="filters.keyword"
          placeholder="搜索摘要或记录 ID..."
          clearable
          style="width: 220px"
          @change="applyFilters"
        >
          <template #prefix-icon><t-icon name="search" /></template>
        </t-input>
        <span class="log-count">
          共 {{ filtered.length }} 条{{ total ? `（库内共 ${total} 条）` : '' }}
          <span v-if="source" :class="['source-tag', source === 'cloud' ? 'source-cloud' : source === 'merged' ? 'source-merged' : 'source-local']">
            {{ source === 'cloud' ? '数据来自云端' : source === 'merged' ? '本地+云端' : '数据来自本地' }}
          </span>
        </span>
      </div>

      <div ref="logTableWrap" class="log-table-wrap">
        <t-loading :loading="loading" size="small" :show-overlay="false">
          <t-table
            :data="paginatedRows"
            :columns="columns"
            row-key="rowKey"
            :hover="true"
            :stripe="true"
            :cell-empty-content="'-'"
            :resizable="true"
            :table-layout="'fixed'"
            :height="tableHeight || undefined"
          >
            <template #empty>
              <t-empty description="暂无操作日志" />
            </template>
          </t-table>
        </t-loading>
      </div>

      <div class="log-footer">
        <t-pagination
          v-model:current="currentPage"
          v-model:page-size="pageSize"
          :page-size-options="[{ value: 50, label: '50 条/页' }, { value: 100, label: '100 条/页' }, { value: 200, label: '200 条/页' }]"
          :total="filtered.length"
          :show-jumper="true"
          @current-change="onPageChange"
          @page-size-change="onPageChange"
        />
      </div>

      <div class="log-note">
        <t-icon name="info-circle-filled" />
        <span>操作日志记录新增、修改、删除与导入操作，含操作人、来源平台与设备，统一存于云端（各端可查），本地亦保留离线副本（365 天 / 5 万条）。无登录平台的操作人记为"匿名用户"。清空操作不可恢复。</span>
      </div>
    </t-card>
  </div>
</template>

<script setup lang="ts">
import { ref, computed, onMounted, onUnmounted, reactive, h } from 'vue'
import { MessagePlugin, DialogPlugin } from 'tdesign-vue-next'
import type { PrimaryTableCol } from 'tdesign-vue-next'
import { operationLogApi, type OperationLogEntry } from '../api'

const loading = ref(false)
// 表格高度：与 DataTable 一致，把 wrap 可视高度同步给 t-table 的 height，
// 实现表头固定、水平滚动条固定在可视区底部（而非数据最末）。
const logTableWrap = ref<HTMLElement | null>(null)
const tableHeight = ref(0)
const allLogs = ref<OperationLogEntry[]>([])
const total = ref(0)
const source = ref<'cloud' | 'local' | 'merged' | ''>('')
const currentPage = ref(1)
const pageSize = ref(100)

const filters = reactive({
  operation: '' as '' | OperationLogEntry['operation'],
  tableName: '',
  platform: '',
  user: '',
  keyword: '',
})

const tableOptions = computed(() => [...new Set(allLogs.value.map(log => log.tableName).filter(Boolean))].sort())
const platformOptions = computed(() => [...new Set(allLogs.value.map(log => log.platform).filter(Boolean))].sort())
const userOptions = computed(() => [...new Set(allLogs.value.map(log => log.user).filter(Boolean))].sort())

const filtered = computed(() => {
  const keyword = filters.keyword.trim().toLowerCase()
  return allLogs.value.filter((log) => {
    if (filters.operation && log.operation !== filters.operation) return false
    if (filters.tableName && log.tableName !== filters.tableName) return false
    if (filters.platform && log.platform !== filters.platform) return false
    if (filters.user && log.user !== filters.user) return false
    if (keyword && !String(log.summary ?? '').toLowerCase().includes(keyword) && !String(log.recordId ?? '').toLowerCase().includes(keyword)) return false
    return true
  })
})

const paginatedRows = computed(() => {
  const start = (currentPage.value - 1) * pageSize.value
  return filtered.value.slice(start, start + pageSize.value)
})

const columns: PrimaryTableCol[] = [
  { colKey: 'ts', title: '时间', width: 170, cell: (_h: any, { row }: any) => formatTime((row as OperationLogEntry).ts) },
  { colKey: 'operation', title: '类型', width: 90, cell: (_h: any, { row }: any) => operationTag((row as OperationLogEntry).operation) },
  { colKey: 'tableName', title: '对象', width: 160, ellipsis: true },
  { colKey: 'summary', title: '操作内容', minWidth: 260, ellipsis: true },
  { colKey: 'recordId', title: '记录 ID', width: 110, ellipsis: true },
  { colKey: 'user', title: '操作人', width: 120, ellipsis: true, cell: (_h: any, { row }: any) => userCell(row as OperationLogEntry) },
  { colKey: 'platform', title: '平台', width: 110, cell: (_h: any, { row }: any) => platformTag((row as OperationLogEntry).platform) },
  { colKey: 'device', title: '设备', width: 140, ellipsis: true, cell: (_h: any, { row }: any) => deviceCell(row as OperationLogEntry) },
]

function formatTime(ts: number): string {
  const date = new Date(ts * 1000)
  const pad = (n: number) => String(n).padStart(2, '0')
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`
}

// operation 单元格渲染（彩色 tag：新增绿 / 修改橙 / 删除红 / 导入蓝）
function operationTag(operation: OperationLogEntry['operation']) {
  const meta = operationMeta(operation)
  return h('span', { class: `op-tag op-${meta.theme}` }, meta.label)
}

// 操作人单元格：匿名用户显示斜体灰色
function userCell(row: OperationLogEntry) {
  const user = row.user || '匿名用户'
  const isAnon = user === '匿名用户'
  return h('span', { class: isAnon ? 'user-anonymous' : 'user-normal' }, user)
}

// 平台单元格：彩色标签
function platformTag(platform: string) {
  const meta = platformMeta(platform)
  return h('span', { class: `platform-tag platform-${meta.key}` }, meta.label)
}

function deviceCell(row: OperationLogEntry) {
  const device = row.device || ''
  if (!device) return h('span', '-')
  const short = device.length > 24 ? device.slice(0, 12) + '…' + device.slice(-8) : device
  return h('span', { title: device }, short)
}

function operationMeta(operation: OperationLogEntry['operation']): { label: string; theme: 'success' | 'warning' | 'danger' | 'primary' } {
  switch (operation) {
    case 'add': return { label: '新增', theme: 'success' }
    case 'update': return { label: '修改', theme: 'warning' }
    case 'delete': return { label: '删除', theme: 'danger' }
    case 'import': return { label: '导入', theme: 'primary' }
    default: return { label: operation, theme: 'primary' }
  }
}
function platformMeta(platform: string): { key: string; label: string } {
  const map: Record<string, string> = {
    '桌面': 'desktop',
    '浏览器': 'browser',
    'Web': 'web',
    'PWA': 'web',
    'Web(PWA)': 'web',
    'Android': 'android',
    'iOS': 'ios',
  }
  const key = map[platform] || 'other'
  const label = platform || '未知'
  return { key, label }
}

function applyFilters() {
  currentPage.value = 1
}

function onPageChange() {
  // 分页状态已由 v-model 维护，无需额外处理
}

async function loadLogs() {
  loading.value = true
  try {
    const result = await operationLogApi.get(500, 0)
    allLogs.value = result.items
    total.value = result.total
    source.value = result.source ?? ''
  } catch (error) {
    MessagePlugin.error('加载操作日志失败')
    console.error('加载操作日志失败', error)
  } finally {
    loading.value = false
  }
}

async function handleClear() {
  try {
    await new Promise<void>((resolve, reject) => {
      const instance = DialogPlugin.confirm({
        header: '清空操作日志',
        body: '确定清空全部操作日志？此操作不可恢复。',
        theme: 'warning',
        confirmBtn: '清空',
        cancelBtn: '取消',
        onConfirm: () => { instance.destroy(); resolve() },
        onClose: () => { instance.destroy(); reject('cancel') },
      })
    })
  } catch {
    return
  }
  try {
    await operationLogApi.clear()
    MessagePlugin.success('操作日志已清空')
    loadLogs()
  } catch (error) {
    MessagePlugin.error('清空操作日志失败')
    console.error('清空操作日志失败', error)
  }
}

function measure() {
  const wrap = logTableWrap.value
  if (!wrap) return
  const h = wrap.clientHeight
  if (h > 0 && h !== tableHeight.value) tableHeight.value = h
}

let observer: ResizeObserver | null = null
onMounted(() => {
  loadLogs()
  requestAnimationFrame(() => measure())
  observer = new ResizeObserver(() => measure())
  if (logTableWrap.value) observer.observe(logTableWrap.value)
})
onUnmounted(() => { observer?.disconnect() })
</script>

<style scoped>
.card-header {
  display: flex;
  align-items: center;
  gap: 10px;
  font-size: 17px;
  font-weight: 600;
  color: var(--text-primary);
}

.header-right {
  margin-left: auto;
  display: flex;
  gap: 10px;
}

.log-toolbar {
  display: flex;
  align-items: center;
  gap: 12px;
  margin-bottom: 12px;
  flex-shrink: 0;
  flex-wrap: wrap;
}

.log-count {
  color: var(--text-muted);
  font-size: 12px;
}

.source-tag {
  margin-left: 6px;
  padding: 0 6px;
  border-radius: 4px;
  font-size: 11px;
  line-height: 18px;
  border: 1px solid transparent;
}

.source-cloud {
  color: #0052d9;
  background: rgba(0, 82, 217, 0.08);
  border-color: rgba(0, 82, 217, 0.3);
}

.source-local {
  color: #666;
  background: rgba(0, 0, 0, 0.05);
  border-color: rgba(0, 0, 0, 0.1);
}

.source-merged {
  color: #00a870;
  background: rgba(0, 168, 112, 0.08);
  border-color: rgba(0, 168, 112, 0.3);
}

.log-table-wrap {
  flex: 1;
  min-height: 0;
  border: 1px solid var(--border);
  border-radius: 10px;
  overflow: auto;
  overscroll-behavior: contain;
  scrollbar-gutter: stable;
  scrollbar-width: thin;
}

.log-footer {
  flex-shrink: 0;
  display: flex;
  justify-content: flex-end;
  padding-top: 12px;
}

.log-note {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 6px;
  margin-top: 12px;
  padding-top: 10px;
  border-top: 1px solid var(--border);
  color: var(--text-muted);
  font-size: 12px;
}

.user-anonymous {
  color: var(--text-muted);
  font-style: italic;
}

.user-normal {
  color: var(--text-primary);
}

.platform-tag {
  display: inline-flex;
  align-items: center;
  padding: 1px 8px;
  border-radius: 4px;
  font-size: 12px;
  line-height: 18px;
  border: 1px solid transparent;
}

.platform-desktop { color: #0052d9; background: rgba(0, 82, 217, 0.08); border-color: rgba(0, 82, 217, 0.3); }
.platform-browser { color: #666; background: rgba(0, 0, 0, 0.05); border-color: rgba(0, 0, 0, 0.1); }
.platform-web { color: #00a870; background: rgba(0, 168, 112, 0.08); border-color: rgba(0, 168, 112, 0.3); }
.platform-android { color: #d5911a; background: rgba(213, 145, 26, 0.08); border-color: rgba(213, 145, 26, 0.3); }
.platform-ios { color: #e34d59; background: rgba(227, 77, 89, 0.08); border-color: rgba(227, 77, 89, 0.3); }
.platform-other { color: var(--text-muted); background: rgba(0, 0, 0, 0.04); border-color: rgba(0, 0, 0, 0.08); }

:deep(.op-tag) {
  display: inline-flex;
  align-items: center;
  padding: 0 6px;
  border-radius: 4px;
  font-size: 12px;
  line-height: 18px;
  border: 1px solid transparent;
}

:deep(.op-success) { color: #00a870; background: rgba(0, 168, 112, 0.1); border-color: rgba(0, 168, 112, 0.3); }
:deep(.op-warning) { color: #d5911a; background: rgba(213, 145, 26, 0.1); border-color: rgba(213, 145, 26, 0.3); }
:deep(.op-danger) { color: #e34d59; background: rgba(227, 77, 89, 0.1); border-color: rgba(227, 77, 89, 0.3); }
:deep(.op-primary) { color: #0052d9; background: rgba(0, 82, 217, 0.08); border-color: rgba(0, 82, 217, 0.3); }

</style>
