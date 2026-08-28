<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { SearchIcon, AddIcon } from 'tdesign-icons-vue-next'
import { webGetAll } from '../api/crud'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import AppNavBar from '../components/AppNavBar.vue'
import AppEmpty from '../components/AppEmpty.vue'
import AppSkeleton from '../components/AppSkeleton.vue'
import ToleranceText from '../components/ToleranceText.vue'

const router = useRouter()
const rows = ref<any[]>([])
const loading = ref(true)
const keyword = ref('')
// 螺丝规格 → 关联冲头/牙板名称（唯一真源为 punch_screw_rel / die_screw_rel 关联表）
const relInfo = ref<Record<string, { punches: string[]; dies: string[] }>>({})

async function loadData() {
  try {
    const [specs, punchRels, dieRels, punchInfos, dieInfos] = await Promise.all([
      webGetAll('螺丝规格表'),
      webGetAll('冲头-螺丝规格关联'),
      webGetAll('牙板-螺丝规格关联'),
      webGetAll('冲头信息表'),
      webGetAll('牙板信息表'),
    ])
    rows.value = [...specs].sort((a, b) => String(a.name ?? '').localeCompare(String(b.name ?? ''), 'zh'))

    const punchMap = new Map(punchInfos.map((p) => [String(p.id), p]))
    const dieMap = new Map(dieInfos.map((d) => [String(d.id), d]))
    const info: Record<string, { punches: string[]; dies: string[] }> = {}
    for (const rel of punchRels) {
      const sid = String(rel.screwSpecId)
      const p = punchMap.get(String(rel.punchId))
      if (p) (info[sid] ??= { punches: [], dies: [] }).punches.push(String(p.name))
    }
    for (const rel of dieRels) {
      const sid = String(rel.screwSpecId)
      const d = dieMap.get(String(rel.dieId))
      if (d) (info[sid] ??= { punches: [], dies: [] }).dies.push(String(d.name))
    }
    // 关联行去重，避免重复关联让卡片上的冲头/牙板数量虚高
    for (const key of Object.keys(info)) {
      info[key].punches = [...new Set(info[key].punches)]
      info[key].dies = [...new Set(info[key].dies)]
    }
    relInfo.value = info
  } catch (e) {
    console.error('[screw-spec] 加载失败', e)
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
    [r.name, r.customerInventoryCode, r.externalId, r.remark, r.customer].some((v) => v && String(v).toLowerCase().includes(k)),
  )
})

function goDetail(id: string) {
  router.push(`/screw-spec/${id}`)
}

function goNew() {
  router.push('/screw-spec/new')
}

// 卡片上展示的公差参数：没有数值的项目不显示
const CARD_PARAMS = [
  { label: '牙径', key: 'threadDiameter' },
  { label: '长度', key: 'length' },
  { label: '头径', key: 'headSize' },
] as const

function paramsOf(r: any): { label: string; value: string }[] {
  return CARD_PARAMS
    .filter((p) => r[p.key] !== undefined && r[p.key] !== null && String(r[p.key]).trim() !== '')
    .map((p) => ({ label: p.label, value: String(r[p.key]) }))
}
</script>

<template>
  <div class="screw">
    <AppNavBar title="螺丝规格">
      <template #right>
        <button class="screw__add" @click="goNew">新增</button>
      </template>
    </AppNavBar>

    <div class="screw__search">
      <t-input v-model="keyword" size="large" placeholder="搜索名称 / 库存码 / 外部ID" clearable>
        <template #prefix-icon><SearchIcon /></template>
      </t-input>
    </div>

    <AppSkeleton v-if="loading" kind="list" />
    <AppEmpty v-else-if="!filtered.length" :text="keyword ? '未找到匹配的规格' : '暂无数据，点右上角新增'" />
    <ul v-else class="screw__list">
      <li v-for="r in filtered" :key="r.id" class="screw-card" @click="goDetail(r.id)">
        <div class="screw-card__head">
          <span class="screw-card__name">{{ r.name }}</span>
          <span v-if="r.customerInventoryCode" class="screw-card__code">{{ r.customerInventoryCode }}</span>
        </div>
        <div v-if="paramsOf(r).length" class="screw-card__params">
          <span v-for="p in paramsOf(r)" :key="p.label" class="param">
            <i>{{ p.label }}</i><b><ToleranceText :value="p.value" /></b>
          </span>
        </div>
        <div class="screw-card__foot">
          <span v-if="r.headType" class="meta">{{ r.headType }}</span>
          <span v-if="r.plating" class="meta">{{ r.plating }}</span>
          <span v-if="r.customer" class="meta meta--customer">{{ r.customer }}</span>
          <span v-if="r.externalId" class="meta meta--ext">{{ r.externalId }}</span>
        </div>
        <div v-if="relInfo[r.id]?.punches?.length || relInfo[r.id]?.dies?.length" class="screw-card__rel">
          <span v-if="relInfo[r.id]?.punches?.length" class="rel-chip rel-chip--punch">
            冲头 {{ relInfo[r.id].punches.length }}
          </span>
          <span v-if="relInfo[r.id]?.dies?.length" class="rel-chip rel-chip--die">
            牙板 {{ relInfo[r.id].dies.length }}
          </span>
          <span class="screw-card__rel-names">
            {{ (relInfo[r.id].punches[0] ?? '') }}{{ relInfo[r.id].punches[0] && relInfo[r.id].dies[0] ? '、' : '' }}{{ (relInfo[r.id].dies[0] ?? '') }}
          </span>
        </div>
      </li>
    </ul>

    <button class="fab" @click="goNew">
      <AddIcon />
    </button>
  </div>
</template>

<style scoped>
.screw {
  min-height: 100%;
  background: var(--bg);
  padding-bottom: calc(4.5rem + var(--safe-bottom));
}

.screw__add {
  padding: 0.45rem 0.9rem;
  border: none;
  border-radius: 999px;
  background: var(--brand);
  color: #fff;
  font-size: 0.95rem;
  font-weight: 600;
  cursor: pointer;
}

.screw__search {
  padding: 0.75rem 1rem 0.5rem;
}

.screw__list {
  list-style: none;
  padding: 0.5rem 1rem 1rem;
  display: flex;
  flex-direction: column;
  gap: 0.75rem;
}

.screw-card {
  padding: 0.95rem 1.05rem;
  border: 1px solid var(--border);
  border-radius: 16px;
  background: var(--card);
  cursor: pointer;
  transition:
    transform 0.1s,
    box-shadow 0.15s;
}

.screw-card:active {
  transform: scale(0.99);
}

.screw-card__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.5rem;
}

.screw-card__name {
  font-size: 1.25rem;
  font-weight: 700;
  color: var(--text-primary);
}

.screw-card__code {
  flex-shrink: 0;
  padding: 0.2rem 0.6rem;
  border-radius: 6px;
  font-size: 0.85rem;
  font-weight: 600;
  color: var(--brand);
  background: var(--brand-lighter);
}

.screw-card__params {
  display: flex;
  gap: 1.1rem;
  margin-top: 0.7rem;
  flex-wrap: wrap;
}

.param {
  display: inline-flex;
  align-items: center;
  gap: 0.35rem;
}

.param i {
  font-style: normal;
  font-size: 0.8rem;
  color: var(--text-muted);
}

.param b {
  font-weight: 600;
  font-size: 1.02rem;
  color: var(--text-primary);
}

.screw-card__foot {
  display: flex;
  gap: 0.4rem;
  margin-top: 0.65rem;
  flex-wrap: wrap;
}

.meta {
  font-size: 0.78rem;
  color: var(--text-secondary);
  background: var(--bg);
  border-radius: 5px;
  padding: 0.12rem 0.5rem;
}

.meta--customer {
  color: var(--brand);
}

.meta--ext {
  color: var(--text-muted);
}

.screw-card__rel {
  display: flex;
  align-items: center;
  gap: 0.4rem;
  margin-top: 0.65rem;
  padding-top: 0.6rem;
  border-top: 1px dashed var(--border);
}

.rel-chip {
  flex-shrink: 0;
  padding: 0.1rem 0.45rem;
  border-radius: 5px;
  font-size: 0.75rem;
  font-weight: 600;
}

.rel-chip--punch {
  background: #f0ebff;
  color: #7c5ce0;
}

.rel-chip--die {
  background: var(--success-light);
  color: var(--success);
}

.screw-card__rel-names {
  flex: 1;
  min-width: 0;
  font-size: 0.82rem;
  color: var(--text-secondary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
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

.fab:active {
  transform: scale(0.95);
}
</style>
