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
        <t-input
          v-model="filters.keyword"
          placeholder="搜索摘要或记录 ID..."
          clearable
          style="width: 260px"
          @change="applyFilters"
        >
          <template #prefix-icon><t-icon name="search" /></template>
        </t-input>
        <span class="log-count">共 {{ filtered.length }} 条{{ total ? `（库内共 ${total} 条）` : '' }}</span>
      </div>

      <div class="log-table-wrap">
        <t-loading :loading="loading" size="small" :show-overlay="false">
          <t-table :data="paginatedRows" :columns="columns" row-key="id" :hover="true" :stripe="true" :cell-empty-content="'-'" table-layout="auto">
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
        <span>操作日志记录新增、修改、删除与导入操作，保留 365 天（最多 5 万条），随数据备份与同步一起保存。清空操作不可恢复。</span>
      </div>
    </t-card>
  </div>
</template>

<script setup lang="ts">
import { ref, computed, onMounted, reactive } from 'vue'
import { MessagePlugin, DialogPlugin } from 'tdesign-vue-next'
import type { PrimaryTableCol } from 'tdesign-vue-next'
import { h } from 'vue'
import { operationLogApi, type OperationLogEntry } from '../api'

const loading = ref(false)
const allLogs = ref<OperationLogEntry[]>([])
const total = ref(0)
const currentPage = ref(1)
const pageSize = ref(100)

const filters = reactive({
  operation: '' as '' | OperationLogEntry['operation'],
  tableName: '',
  keyword: '',
})

const tableOptions = computed(() => [...new Set(allLogs.value.map(log => log.tableName).filter(Boolean))].sort())

const filtered = computed(() => {
  const keyword = filters.keyword.trim().toLowerCase()
  return allLogs.value.filter((log) => {
    if (filters.operation && log.operation !== filters.operation) return false
    if (filters.tableName && log.tableName !== filters.tableName) return false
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
  { colKey: 'tableName', title: '对象', width: 170, ellipsis: true },
  { colKey: 'summary', title: '操作内容', minWidth: 320, ellipsis: true },
  { colKey: 'recordId', title: '记录 ID', width: 130, ellipsis: true },
]

function formatTime(ts: number): string {
  const date = new Date(ts * 1000)
  const pad = (n: number) => String(n).padStart(2, '0')
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`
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

// operation 单元格渲染（用 t-tag）
function operationTag(operation: OperationLogEntry['operation']) {
  const meta = operationMeta(operation)
  return h('span', { class: 'op-tag' }, meta.label)
}

function onPageChange() {
  // 分页状态已由 v-model 维护，无需额外处理
}

function applyFilters() {
  currentPage.value = 1
}

async function loadLogs() {
  loading.value = true
  try {
    const result = await operationLogApi.get(500, 0)
    allLogs.value = result.items
    total.value = result.total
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

onMounted(loadLogs)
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
}

.log-count {
  color: var(--text-muted);
  font-size: 12px;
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
</style>
