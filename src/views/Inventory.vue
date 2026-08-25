<template>
  <div class="page-container">
    <t-card>
      <template #header>
        <div class="card-header">
          <t-icon name="chart-bar" />
          <span>库存汇总</span>
        </div>
      </template>

      <div class="inventory-content">
        <div class="inventory-intro">
          <div>
            <h2>库存状态总览</h2>
            <p>按物料类别查看当前库存、安全库存与补货状态。</p>
          </div>
          <span class="inventory-count">{{ activeStockCount }} 项</span>
        </div>

        <t-tabs v-model="activeTab" class="inventory-tabs">
          <t-tab-panel value="punch" label="冲头库存">
            <StockTable :data="punchStock" table-id="inventory.punch" name-label="冲头名称" :loading="loading" />
          </t-tab-panel>
          <t-tab-panel value="die" label="牙板库存">
            <StockTable :data="dieStock" table-id="inventory.die" name-label="牙板名称" :loading="loading" />
          </t-tab-panel>
          <t-tab-panel value="belt" label="皮带库存">
            <StockTable :data="beltStock" table-id="inventory.belt" name-label="皮带名称" :loading="loading" />
          </t-tab-panel>
          <t-tab-panel value="mainMold" label="主模具库存">
            <StockTable :data="mainMoldStock" table-id="inventory.main-mold" name-label="主模具名称" :loading="loading" />
          </t-tab-panel>
          <t-tab-panel value="scissor" label="剪刀库存">
            <StockTable :data="scissorStock" table-id="inventory.scissor" name-label="剪刀名称" :loading="loading" />
          </t-tab-panel>
          <t-tab-panel value="upperPunch" label="上冲库存">
            <StockTable :data="upperPunchStock" table-id="inventory.upper-punch" name-label="上冲名称" :loading="loading" />
          </t-tab-panel>
        </t-tabs>
      </div>
    </t-card>
  </div>
</template>

<script setup lang="ts">
import { computed, ref, onMounted } from 'vue'
import { stockCalcApi } from '../api'
import { showDetailedError } from '../utils/errorFeedback'
import StockTable from '../components/StockTable.vue'
import { useSyncRefresh } from '../composables/useSyncRefresh'

const activeTab = ref('punch')
const punchStock = ref<any[]>([])
const dieStock = ref<any[]>([])
const beltStock = ref<any[]>([])
const mainMoldStock = ref<any[]>([])
const scissorStock = ref<any[]>([])
const upperPunchStock = ref<any[]>([])
const loading = ref(true)

const activeStockCount = computed(() => {
  const stockByTab: Record<string, any[]> = {
    punch: punchStock.value,
    die: dieStock.value,
    belt: beltStock.value,
    mainMold: mainMoldStock.value,
    scissor: scissorStock.value,
    upperPunch: upperPunchStock.value,
  }

  return stockByTab[activeTab.value]?.length ?? 0
})

async function loadData() {
  loading.value = true
  try {
    const result = await stockCalcApi.calculateAll()
    punchStock.value = result.punch || []
    dieStock.value = result.die || []
    beltStock.value = result.belt || []
    mainMoldStock.value = result.mainMold || []
    scissorStock.value = result.scissor || []
    upperPunchStock.value = result.upperPunch || []
  } catch (error) {
    showDetailedError('加载库存汇总', error)
  } finally {
    loading.value = false
  }
}

onMounted(loadData)
useSyncRefresh(loadData)
</script>

<style scoped>
.inventory-content {
  flex: 1;
  min-height: 0;
  display: flex;
  flex-direction: column;
  padding: 4px 2px 2px;
}

.inventory-intro {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 24px;
  padding: 8px 4px 18px;
}

.inventory-intro h2 {
  margin: 0;
  color: var(--text-primary);
  font-size: 18px;
  font-weight: 650;
  letter-spacing: -0.01em;
}

.inventory-intro p {
  margin: 5px 0 0;
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.5;
}

.inventory-count {
  flex: none;
  padding: 7px 12px;
  color: var(--td-brand-color, var(--primary));
  font-size: 13px;
  font-weight: 600;
  background: var(--td-brand-color-light, color-mix(in srgb, var(--primary) 10%, transparent));
  border: 1px solid color-mix(in srgb, var(--td-brand-color, var(--primary)) 25%, transparent);
  border-radius: 999px;
}

.inventory-tabs {
  flex: 1;
  min-height: 0;
  display: flex;
  flex-direction: column;
}

.inventory-tabs :deep(.t-tabs__header) {
  margin-bottom: 14px;
}

.inventory-tabs :deep(.t-tabs__content) {
  flex: 1;
  min-height: 0;
}

.inventory-tabs :deep(.t-tab-panel) {
  height: 100%;
  min-height: 0;
}

@media (max-width: 720px) {
  .inventory-intro {
    align-items: flex-start;
    padding-bottom: 14px;
  }

  .inventory-intro p {
    max-width: 32ch;
  }
}
</style>
