<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { webCalculateAllStock, type StockRow } from '../api/stock'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import AppNavBar from '../components/AppNavBar.vue'
import AppEmpty from '../components/AppEmpty.vue'
import AppSkeleton from '../components/AppSkeleton.vue'

const TYPES = [
  { key: 'punch', label: '冲头' },
  { key: 'die', label: '牙板' },
  { key: 'belt', label: '皮带' },
  { key: 'mainMold', label: '主模具' },
  { key: 'scissor', label: '剪刀' },
  { key: 'upperPunch', label: '上冲' },
] as const

const stock = ref<Record<string, StockRow[]>>({})
const loading = ref(true)
const active = ref<(typeof TYPES)[number]['key']>('punch')

async function loadData() {
  loading.value = true
  try {
    stock.value = await webCalculateAllStock()
  } catch (e) {
    console.error('[inventory] 加载失败', e)
  } finally {
    loading.value = false
  }
}

useSyncRefresh(loadData)
onMounted(loadData)

const currentList = computed(() => stock.value[active.value] ?? [])

const summary = computed(() => {
  const flat = Object.values(stock.value).flat()
  return {
    need: flat.filter((r) => r.status === '需入库').length,
    total: flat.length,
  }
})
</script>

<template>
  <div class="inventory">
    <AppNavBar title="库存" show-back />

    <div class="inventory__summary">
      <div class="sum-item">
        <span class="sum-item__value">{{ summary.total }}</span>
        <span class="sum-item__label">在库种类</span>
      </div>
      <div class="sum-item sum-item--warn">
        <span class="sum-item__value">{{ summary.need }}</span>
        <span class="sum-item__label">需入库</span>
      </div>
    </div>

    <div class="inventory__tabs">
      <button
        v-for="t in TYPES"
        :key="t.key"
        class="inv-tab"
        :class="{ 'is-active': active === t.key }"
        @click="active = t.key"
      >
        {{ t.label }}
      </button>
    </div>

    <AppSkeleton v-if="loading" kind="list" :count="5" />
    <AppEmpty v-else-if="!currentList.length" text="暂无库存数据" />
    <ul v-else class="inventory__list">
      <li v-for="r in currentList" :key="r.itemId" class="stock-row">
        <span class="stock-row__name">{{ r.name }}</span>
        <span class="stock-row__nums">
          <span class="stock-row__num">当前 <b :class="r.currentStock < r.safetyStock ? 'is-low' : ''">{{ r.currentStock }}</b></span>
          <span class="stock-row__num">安全 <b>{{ r.safetyStock }}</b></span>
        </span>
        <span class="stock-row__status" :class="r.status === '需入库' ? 'is-need' : 'is-ok'">
          {{ r.status }}
        </span>
      </li>
    </ul>
  </div>
</template>

<style scoped>
.inventory {
  min-height: 100%;
  background: var(--bg);
  padding-bottom: calc(2rem + var(--safe-bottom));
}

.inventory__summary {
  display: flex;
  gap: 0.8rem;
  margin: 1rem;
}

.sum-item {
  flex: 1;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 0.2rem;
  padding: 1rem 0.5rem;
  border-radius: 14px;
  background: var(--card);
  border: 1px solid var(--border);
}

.sum-item--warn .sum-item__value {
  color: var(--warning);
}

.sum-item__value {
  font-size: 1.6rem;
  font-weight: 700;
  color: var(--brand);
}

.sum-item__label {
  font-size: 0.85rem;
  color: var(--text-muted);
}

.inventory__tabs {
  display: flex;
  gap: 0.35rem;
  margin: 0 1rem 0.75rem;
  padding: 0.3rem;
  border-radius: 12px;
  background: var(--card);
  border: 1px solid var(--border);
  overflow-x: auto;
}

.inv-tab {
  flex-shrink: 0;
  padding: 0.5rem 0.85rem;
  border: none;
  border-radius: 9px;
  font-size: 0.95rem;
  font-weight: 500;
  color: var(--text-secondary);
  background: transparent;
  cursor: pointer;
}

.inv-tab.is-active {
  background: var(--brand);
  color: #fff;
  font-weight: 600;
}

.inventory__state {
  padding: 3rem 0;
  text-align: center;
  color: var(--text-muted);
}

.inventory__list {
  list-style: none;
  margin: 0 1rem;
  display: flex;
  flex-direction: column;
  gap: 0.6rem;
}

.stock-row {
  display: flex;
  align-items: center;
  gap: 0.75rem;
  padding: 0.9rem 1rem;
  border-radius: 14px;
  background: var(--card);
  border: 1px solid var(--border);
}

.stock-row__name {
  flex: 1;
  min-width: 0;
  font-size: 1.05rem;
  font-weight: 600;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.stock-row__nums {
  display: inline-flex;
  flex-direction: column;
  align-items: flex-end;
  gap: 0.15rem;
  flex-shrink: 0;
}

.stock-row__num {
  font-size: 0.82rem;
  color: var(--text-muted);
}

.stock-row__num b {
  font-weight: 700;
  color: var(--text-primary);
}

.stock-row__num b.is-low {
  color: var(--danger);
}

.stock-row__status {
  flex-shrink: 0;
  padding: 0.2rem 0.6rem;
  border-radius: 999px;
  font-size: 0.8rem;
  font-weight: 600;
}

.stock-row__status.is-need {
  background: var(--danger-light);
  color: var(--danger);
}

.stock-row__status.is-ok {
  background: var(--success-light);
  color: var(--success);
}
</style>
