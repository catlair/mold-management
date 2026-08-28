<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { SearchIcon, AddIcon } from 'tdesign-icons-vue-next'
import { webGetAll } from '../api/crud'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import AppNavBar from '../components/AppNavBar.vue'
import AppEmpty from '../components/AppEmpty.vue'
import AppSkeleton from '../components/AppSkeleton.vue'

const router = useRouter()
const rows = ref<any[]>([])
const loading = ref(true)
const keyword = ref('')
// 牙板 → 关联螺丝名称（唯一真源为 die_screw_rel 关联表）
const relInfo = ref<Record<string, string[]>>({})

async function loadData() {
  try {
    const [dies, rels, screws] = await Promise.all([
      webGetAll('牙板信息表'),
      webGetAll('牙板-螺丝规格关联'),
      webGetAll('螺丝规格表'),
    ])
    rows.value = [...dies].sort((a, b) => String(a.name ?? '').localeCompare(String(b.name ?? ''), 'zh'))

    const screwMap = new Map(screws.map((s) => [String(s.id), s]))
    const info: Record<string, string[]> = {}
    for (const rel of rels) {
      const did = String(rel.dieId)
      const s = screwMap.get(String(rel.screwSpecId))
      if (s) (info[did] ??= []).push(String(s.name))
    }
    for (const key of Object.keys(info)) {
      info[key] = [...new Set(info[key])]
    }
    relInfo.value = info
  } catch (e) {
    console.error('[die] 加载失败', e)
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
    [r.name, r.machineType, r.wireDiameter, r.remark].some((v) => v && String(v).toLowerCase().includes(k)),
  )
})

function goDetail(d: any) {
  router.push(`/die/detail/${encodeURIComponent(d.id)}`)
}
</script>

<template>
  <div class="die">
    <AppNavBar title="牙板">
      <template #right>
        <button class="die__add" @click="router.push('/die/new')">新增</button>
      </template>
    </AppNavBar>

    <div class="die__search">
      <t-input v-model="keyword" size="large" placeholder="搜索名称 / 机型 / 线径" clearable>
        <template #prefix-icon><SearchIcon /></template>
      </t-input>
    </div>

    <AppSkeleton v-if="loading" kind="list" />
    <AppEmpty v-else-if="!filtered.length" :text="keyword ? '未找到匹配的牙板' : '暂无数据，点右上角新增'" />
    <ul v-else class="die__list">
      <li v-for="r in filtered" :key="r.id" class="die-card" @click="goDetail(r)">
        <div class="die-card__head">
          <span class="die-card__name">{{ r.name }}</span>
        </div>
        <div class="die-card__tags">
          <span v-if="r.machineType" class="tag tag--brand">机型 {{ r.machineType }}</span>
          <span v-if="r.wireDiameter" class="tag tag--outline">线径 {{ r.wireDiameter }}</span>
          <span v-if="r.safetyStock != null && r.safetyStock !== ''" class="tag tag--warn">安全库存 {{ r.safetyStock }}</span>
        </div>
        <div v-if="relInfo[r.id]?.length" class="die-card__rel">
          <span class="rel-chip">螺丝</span>
          <span class="die-card__rel-names">
            {{ relInfo[r.id].slice(0, 3).join('、') }}<template v-if="relInfo[r.id].length > 3"> 等 {{ relInfo[r.id].length }} 个</template>
          </span>
        </div>
      </li>
    </ul>

    <button class="fab" @click="router.push('/die/new')"><AddIcon /></button>
  </div>
</template>

<style scoped>
.die {
  min-height: 100%;
  background: var(--bg);
  padding-bottom: calc(4.5rem + var(--safe-bottom));
}

.die__add {
  padding: 0.45rem 0.9rem;
  border: none;
  border-radius: 999px;
  background: var(--brand);
  color: #fff;
  font-size: 0.95rem;
  font-weight: 600;
  cursor: pointer;
}

.die__search {
  padding: 0.75rem 1rem 0.5rem;
}

.die__state {
  padding: 3rem 0;
  text-align: center;
  color: var(--text-muted);
}

.die__list {
  list-style: none;
  padding: 0.5rem 1rem 1rem;
  display: flex;
  flex-direction: column;
  gap: 0.75rem;
}

.die-card {
  padding: 0.95rem 1.05rem;
  border: 1px solid var(--border);
  border-radius: 16px;
  background: var(--card);
  cursor: pointer;
  transition: transform 0.1s;
}

.die-card:active {
  transform: scale(0.99);
}

.die-card__name {
  font-size: 1.2rem;
  font-weight: 700;
  color: var(--text-primary);
  word-break: break-all;
}

.die-card__tags {
  display: flex;
  flex-wrap: wrap;
  gap: 0.4rem;
  margin-top: 0.6rem;
}

.tag {
  display: inline-flex;
  align-items: center;
  padding: 0.15rem 0.55rem;
  border-radius: 6px;
  font-size: 0.82rem;
  font-weight: 500;
}

.tag--brand {
  background: var(--brand-lighter);
  color: var(--brand);
}

.tag--outline {
  border: 1px solid var(--border);
  color: var(--text-secondary);
}

.tag--warn {
  background: var(--warning-light);
  color: var(--warning);
}

.die-card__rel {
  display: flex;
  align-items: center;
  gap: 0.4rem;
  margin-top: 0.6rem;
  padding-top: 0.55rem;
  border-top: 1px dashed var(--border);
}

.rel-chip {
  flex-shrink: 0;
  padding: 0.1rem 0.45rem;
  border-radius: 5px;
  font-size: 0.75rem;
  font-weight: 600;
  color: var(--success);
  background: var(--success-light);
}

.die-card__rel-names {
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
</style>
