<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRoute } from 'vue-router'
import { SearchIcon, AddIcon } from 'tdesign-icons-vue-next'
import { MessagePlugin } from 'tdesign-vue-next'
import { webGetAll } from '../api/crud'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import AppNavBar from '../components/AppNavBar.vue'
import AppEmpty from '../components/AppEmpty.vue'
import AppSkeleton from '../components/AppSkeleton.vue'

// 通用业务表（皮带/主模具/剪刀/上冲）映射：路由 type → 中文表名与标题
const TYPE_MAP: Record<string, { table: string; title: string }> = {
  belt: { table: '皮带信息表', title: '皮带' },
  'main-mold': { table: '主模具信息表', title: '主模具' },
  scissor: { table: '剪刀信息表', title: '剪刀' },
  'upper-punch': { table: '上冲信息表', title: '上冲' },
}

const route = useRoute()
const type = String(route.params.type ?? 'belt')
const meta = TYPE_MAP[type] ?? TYPE_MAP['belt']

const rows = ref<any[]>([])
const loading = ref(true)
const keyword = ref('')

// 除主字段外优先展示的业务副字段（存在则显示）
const AUX_FIELDS = ['spec', 'machine', 'machineType', 'wireDiameter', 'holeDiameter', 'diameter', 'safetyStock']
// 副字段的中文展示名（否则页面上会直接渲染英文键名）
const AUX_LABELS: Record<string, string> = {
  spec: '规格',
  machine: '机器',
  machineType: '机型',
  wireDiameter: '线径',
  holeDiameter: '孔径',
  diameter: '直径',
  safetyStock: '安全库存',
}

async function loadData() {
  try {
    const data = await webGetAll(meta.table)
    rows.value = [...data].sort((a, b) => String(a.name ?? '').localeCompare(String(b.name ?? ''), 'zh'))
  } catch (e) {
    console.error('[business] 加载失败', e)
  } finally {
    loading.value = false
  }
}

useSyncRefresh(loadData)
onMounted(loadData)

const filtered = computed(() => {
  const k = keyword.value.trim().toLowerCase()
  if (!k) return rows.value
  return rows.value.filter((r) =>
    [r.name, ...AUX_FIELDS.map((f) => r[f])].some((v) => v && String(v).toLowerCase().includes(k)),
  )
})

function notifyNotReady() {
  MessagePlugin.info('新增功能开发中')
}

function auxOf(r: any): { label: string; value: string }[] {
  const out: { label: string; value: string }[] = []
  for (const f of AUX_FIELDS) {
    const v = r[f]
    if (v !== undefined && v !== null && String(v) !== '') {
      out.push({ label: AUX_LABELS[f] ?? f, value: String(v) })
    }
  }
  return out.slice(0, 3)
}
</script>

<template>
  <div class="biz">
    <AppNavBar :title="meta.title" show-back>
      <template #right>
        <button class="biz__add" @click="notifyNotReady">新增</button>
      </template>
    </AppNavBar>

    <div class="biz__search">
      <t-input v-model="keyword" size="large" placeholder="搜索名称 / 规格" clearable>
        <template #prefix-icon><SearchIcon /></template>
      </t-input>
    </div>

    <AppSkeleton v-if="loading" kind="list" />
    <AppEmpty v-else-if="!filtered.length" :text="keyword ? '未找到匹配记录' : '暂无数据'" />
    <ul v-else class="biz__list">
      <li v-for="r in filtered" :key="r.id" class="biz-card">
        <div class="biz-card__head">
          <span class="biz-card__name">{{ r.name }}</span>
        </div>
        <div v-if="auxOf(r).length" class="biz-card__aux">
          <span v-for="a in auxOf(r)" :key="a.label" class="aux">
            {{ a.label }} {{ a.value }}
          </span>
        </div>
      </li>
    </ul>

    <button class="fab" @click="notifyNotReady"><AddIcon /></button>
  </div>
</template>

<style scoped>
.biz {
  min-height: 100%;
  background: var(--bg);
  padding-bottom: calc(4.5rem + var(--safe-bottom));
}

.biz__add {
  padding: 0.45rem 0.9rem;
  border: none;
  border-radius: 999px;
  background: var(--brand);
  color: #fff;
  font-size: 0.95rem;
  font-weight: 600;
  cursor: pointer;
}

.biz__search {
  padding: 0.75rem 1rem 0.5rem;
}

.biz__state {
  padding: 3rem 0;
  text-align: center;
  color: var(--text-muted);
}

.biz__list {
  list-style: none;
  padding: 0.5rem 1rem 1rem;
  display: flex;
  flex-direction: column;
  gap: 0.75rem;
}

.biz-card {
  padding: 0.95rem 1.05rem;
  border: 1px solid var(--border);
  border-radius: 16px;
  background: var(--card);
}

.biz-card__name {
  font-size: 1.2rem;
  font-weight: 700;
  color: var(--text-primary);
  word-break: break-all;
}

.biz-card__aux {
  display: flex;
  flex-wrap: wrap;
  gap: 0.4rem;
  margin-top: 0.6rem;
}

.aux {
  padding: 0.15rem 0.55rem;
  border-radius: 6px;
  font-size: 0.82rem;
  font-weight: 500;
  background: var(--bg);
  color: var(--text-secondary);
}

.fab {
  position: fixed;
  right: 1.2rem;
  bottom: calc(5rem + var(--safe-bottom));
  width: 3.4rem;
  height: 3.4rem;
  border: none;
  border-radius: 50%;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  font-size: 1.6rem;
  color: #fff;
  background: linear-gradient(135deg, var(--brand) 0%, var(--brand-light) 100%);
  box-shadow: 0 6px 18px rgba(61, 111, 224, 0.35);
  cursor: pointer;
  z-index: 60;
}
</style>
