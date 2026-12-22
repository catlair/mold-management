<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { SearchIcon } from 'tdesign-icons-vue-next'
import { webGetAll } from '../api/crud'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import { useSearchKeyword } from '../composables/useSearchKeyword'
import AppNavBar from '../components/AppNavBar.vue'
import AppEmpty from '../components/AppEmpty.vue'
import AppSkeleton from '../components/AppSkeleton.vue'
import ToleranceText from '../components/ToleranceText.vue'
import { normalizeSearchText } from '../utils/searchNormalize'
import { punchNameContains } from '../utils/punchName'

const router = useRouter()
const rows = ref<any[]>([])
const loading = ref(true)
const keyword = useSearchKeyword('screw-spec:keyword')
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
  const k = normalizeSearchText(keyword.value.trim())
  if (!k) return rows.value
  const kwRaw = keyword.value.trim()
  return rows.value.filter((r) => {
    if ([r.name, r.customerInventoryCode, r.externalId, r.remark, r.customer].some((v) => v && normalizeSearchText(String(v)).includes(k))) return true
    // 关联冲头走简写兼容（40p 命中关联了 JMP M40 的螺丝），关联牙板普通包含
    const rel = relInfo.value[r.id]
    if (rel?.punches?.some((n) => punchNameContains(n, kwRaw))) return true
    if (rel?.dies?.some((n) => normalizeSearchText(n).includes(k))) return true
    return false
  })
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
    <AppNavBar title="螺丝规格" show-back>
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
          <span v-if="r.headType" class="type-tag type-tag--head">{{ r.headType }}</span>
          <span v-if="r.threadType" class="type-tag type-tag--thread">{{ r.threadType }}</span>
        </div>
        <div v-if="paramsOf(r).length" class="screw-card__params">
          <span v-for="p in paramsOf(r)" :key="p.label" class="param">
            <i>{{ p.label }}</i><b><ToleranceText :value="p.value" /></b>
          </span>
        </div>
        <div v-if="r.customerInventoryCode || r.externalId || r.customer || r.plating" class="screw-card__codes">
          <span v-if="r.customerInventoryCode" class="meta meta--code">{{ r.customerInventoryCode }}</span>
          <span v-if="r.externalId" class="meta meta--ext">{{ r.externalId }}</span>
          <span v-if="r.customer" class="meta meta--customer">{{ r.customer }}</span>
          <span v-if="r.plating" class="meta">{{ r.plating }}</span>
        </div>
        <p v-if="r.remark" class="screw-card__remark">{{ r.remark }}</p>
        <div
          v-if="relInfo[r.id]?.punches?.length || relInfo[r.id]?.dies?.length || r.punch === '无' || r.die === '无'"
          class="screw-card__rel"
        >
          <span
            v-for="p in relInfo[r.id]?.punches ?? []"
            :key="`p-${p}`"
            class="rel-name rel-name--punch"
          >{{ p }}</span>
          <span v-if="!relInfo[r.id]?.punches?.length && r.punch === '无'" class="rel-none">无需冲头</span>
          <span
            v-for="d in relInfo[r.id]?.dies ?? []"
            :key="`d-${d}`"
            class="rel-name rel-name--die"
          >{{ d }}</span>
          <span v-if="!relInfo[r.id]?.dies?.length && r.die === '无'" class="rel-none">无需牙板</span>
        </div>
      </li>
    </ul>

      </div>
</template>

<style scoped>
.screw {
  min-height: 100%;
  background: var(--bg);
  padding-bottom: calc(4.5rem + var(--safe-bottom));
}

.screw__add {
  padding: 0.3rem 0.7rem;
  border: none;
  border-radius: 999px;
  background: var(--brand);
  color: #fff;
  font-size: 0.85rem;
  font-weight: 600;
  cursor: pointer;
}

.screw__search {
  padding: 0.75rem 1rem 0.5rem;
  /* 滚动时常驻：吸在 navbar（3rem 高）下方，底色遮住列表 */
  position: sticky;
  top: 3rem;
  z-index: 40;
  background: var(--bg);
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
  gap: 0.45rem;
  flex-wrap: wrap;
}

.screw-card__name {
  font-size: 1.25rem;
  font-weight: 700;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

/* 名称后跟随的头型 / 牙型：紫色=头型（冲头成形），绿色=牙型（牙板成形），与关联标签同色系 */
.type-tag {
  flex-shrink: 0;
  padding: 0.12rem 0.5rem;
  border-radius: 6px;
  font-size: 0.78rem;
  font-weight: 500;
  border: 1px solid currentColor;
}

.type-tag--head {
  color: #7c5ce0;
}

.type-tag--thread {
  color: var(--success);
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

/* 库存码 / 外部ID / 客户 / 电镀：单独一排 */
.screw-card__codes {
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

.meta--code {
  font-weight: 600;
  color: var(--brand);
  background: var(--brand-lighter);
}

.meta--customer {
  color: var(--brand);
}

.meta--ext {
  color: var(--text-muted);
}

.screw-card__remark {
  margin-top: 0.55rem;
  font-size: 0.82rem;
  color: var(--text-muted);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

/* 关联冲头 / 牙板：彩色文字 + 同色边框区分，直接列名字 */
.screw-card__rel {
  display: flex;
  align-items: center;
  gap: 0.35rem;
  margin-top: 0.65rem;
  padding-top: 0.6rem;
  border-top: 1px dashed var(--border);
  flex-wrap: wrap;
}

.rel-name {
  display: inline-flex;
  align-items: center;
  max-width: 100%;
  padding: 0.12rem 0.55rem;
  border: 1px solid currentColor;
  border-radius: 6px;
  font-size: 0.8rem;
  font-weight: 600;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.rel-name--punch {
  color: #7c5ce0;
}

.rel-name--die {
  color: var(--success);
}

/* 无需冲头/牙板：灰色虚边，与彩色关联标签明显区分 */
.rel-none {
  display: inline-flex;
  align-items: center;
  padding: 0.12rem 0.55rem;
  border: 1px dashed var(--border);
  border-radius: 6px;
  font-size: 0.8rem;
  color: var(--text-muted);
  background: var(--bg);
}


</style>
