<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { DialogPlugin, MessagePlugin } from 'tdesign-vue-next'
import { DeleteIcon, ChevronRightIcon, EditIcon } from 'tdesign-icons-vue-next'
import { webGetAll, webDelete, webUpdate, webLogOperation } from '../api/crud'
import { loadIdMap } from '../api/outbox'
import { formatQuantity } from '../utils/quantity'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import { useSyncing } from '../composables/useSyncing'
import AppNavBar from '../components/AppNavBar.vue'
import AppEmpty from '../components/AppEmpty.vue'
import AppSkeleton from '../components/AppSkeleton.vue'

const router = useRouter()
const { syncing } = useSyncing()

interface OrderRow {
  id: string
  screwSpecId: string
  submitDate: string
  deliveryDate: string
  quantity: string
}

const orders = ref<OrderRow[]>([])
// 规格可能被删除：名称查不到时回退 #id，点击仍可跳详情（详情页会显示记录不存在）
const specNames = ref<Record<string, string>>({})
const loading = ref(true)

// 本地时区今天（YYYY-MM-DD）：用于交货日期过期的红字提醒（避免用 UTC 的 toISOString 偏差）
const todayStr = (() => {
  const d = new Date()
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
})()

async function loadData() {
  try {
    const [raw, specs] = await Promise.all([webGetAll('最近订单'), webGetAll('螺丝规格表')])
    specNames.value = Object.fromEntries(specs.map((s) => [String(s.id), s.name ? String(s.name) : `#${s.id}`]))
    // 最近在前：按提交日期倒序，无提交日期的靠后，再按更新时间倒序
    orders.value = (raw as unknown as OrderRow[])
      .map((o) => ({
        id: String(o.id),
        screwSpecId: String(o.screwSpecId ?? ''),
        submitDate: String(o.submitDate ?? ''),
        deliveryDate: String(o.deliveryDate ?? ''),
        quantity: String(o.quantity ?? ''),
      }))
      .sort((a, b) => {
        if (a.submitDate !== b.submitDate) return a.submitDate < b.submitDate ? 1 : -1
        return 0
      })
  } catch (e) {
    console.error('[orders] 加载失败', e)
    MessagePlugin.error('订单加载失败，请重试')
  } finally {
    loading.value = false
  }
}

useSyncRefresh(loadData)
onMounted(loadData)

const ordersWithSpec = computed(() =>
  orders.value.map((o) => ({ ...o, specName: specNames.value[o.screwSpecId] ?? `#${o.screwSpecId}` })),
)

function goSpec(o: OrderRow) {
  // 离线规格可能在同步时换发正式 ID：跳转前按映射跟进
  const mapped = loadIdMap()[o.screwSpecId] ?? o.screwSpecId
  router.push(`/screw-spec/${encodeURIComponent(mapped)}`)
}

function goNew() {
  router.push('/order/new')
}

// ---- 长按卡片修改订单量 ----
const editVisible = ref(false)
const editSaving = ref(false)
const editTarget = ref<OrderRow | null>(null)
const editQty = ref('')
// 长按计时器与位移阈值：按下 500ms 且未滚动超过 10px 触发，避免与点击/滚动冲突
let pressTimer = 0
let pressStart = { x: 0, y: 0 }
let longPressed = false

function onCardTouchStart(o: OrderRow, e: TouchEvent) {
  const t = e.touches[0]
  if (!t) return
  pressStart = { x: t.clientX, y: t.clientY }
  longPressed = false
  clearTimeout(pressTimer)
  pressTimer = window.setTimeout(() => {
    longPressed = true
    openEdit(o)
  }, 500)
}

function onCardTouchMove(e: TouchEvent) {
  const t = e.touches[0]
  if (!t) return
  // 滚动（位移超阈值）取消长按
  if (Math.abs(t.clientX - pressStart.x) > 10 || Math.abs(t.clientY - pressStart.y) > 10) {
    clearTimeout(pressTimer)
  }
}

function onCardTouchEnd() {
  clearTimeout(pressTimer)
}

function onCardClick(o: OrderRow) {
  // 长按触发的松手不应再当点击跳详情
  if (longPressed) {
    longPressed = false
    return
  }
  goSpec(o)
}

function openEdit(o: OrderRow) {
  editTarget.value = o
  editQty.value = o.quantity
  editVisible.value = true
}

async function saveEdit() {
  const target = editTarget.value
  if (!target || editSaving.value) return
  const qty = editQty.value.trim()
  if (!qty || Number.isNaN(Number(qty)) || Number(qty) < 0) {
    MessagePlugin.warning('请输入有效的订单数量')
    return
  }
  editSaving.value = true
  try {
    const upd = await webUpdate('最近订单', target.id, { quantity: qty })
    webLogOperation({
      table_name: '最近订单',
      operation: 'update',
      record_id: target.id,
      summary: `修改订单量：${specNames.value[target.screwSpecId] ?? '#' + target.screwSpecId} ${target.quantity} → ${qty}`,
    }).catch(() => {})
    orders.value = orders.value.map((o) => (o.id === target.id ? { ...o, quantity: qty } : o))
    editVisible.value = false
    if (!(upd as any)?._queued) MessagePlugin.success('订单量已修改')
  } catch (e) {
    // 失败必须如实提示（云端未生效时不显示成功）
    MessagePlugin.error(`修改失败：${e instanceof Error ? e.message : String(e)}`)
  } finally {
    editSaving.value = false
  }
}

onBeforeUnmount(() => clearTimeout(pressTimer))

function onDelete(o: OrderRow, e: Event) {
  e.stopPropagation()
  const name = specNames.value[o.screwSpecId] ?? `#${o.screwSpecId}`
  let deleting = false
  const dialog = DialogPlugin.confirm({
    header: '删除确认',
    body: `确定删除「${name}」的这条订单吗？`,
    confirmBtn: { content: '删除', theme: 'danger' },
    cancelBtn: '取消',
    onConfirm: async () => {
      if (deleting) return
      deleting = true
      dialog.setConfirmLoading(true)
      try {
        const ok = await webDelete('最近订单', o.id)
        if (!ok) {
          MessagePlugin.error('删除失败：云端拒绝该操作，请检查登录状态后重试')
          return
        }
        webLogOperation({ table_name: '最近订单', operation: 'delete', record_id: o.id, summary: `删除订单：${name}` }).catch(() => {})
        orders.value = orders.value.filter((x) => x.id !== o.id)
        MessagePlugin.success('已删除')
      } catch (err) {
        MessagePlugin.error(err instanceof Error ? err.message : '删除失败')
      } finally {
        dialog.destroy()
      }
    },
    onClose: () => dialog.destroy(),
  })
}
</script>

<template>
  <div class="orders">
    <AppNavBar title="最近订单" show-back>
      <template #right>
        <button class="orders__add" @click="goNew">新增</button>
      </template>
    </AppNavBar>

    <!-- 同步进行中：本地列表可能随后被云端结果更新（含增删），提示避免误解 -->
    <p v-if="syncing" class="orders__syncing">云端同步中，列表稍后自动更新…</p>

    <AppSkeleton v-if="loading" kind="list" />
    <AppEmpty v-else-if="!ordersWithSpec.length" text="暂无订单，点右上角新增" />
    <ul v-else class="orders__list">
      <li
        v-for="o in ordersWithSpec"
        :key="o.id"
        class="order-card"
        @click="onCardClick(o)"
        @touchstart="onCardTouchStart(o, $event)"
        @touchmove="onCardTouchMove"
        @touchend="onCardTouchEnd"
        @touchcancel="onCardTouchEnd"
      >
        <div class="order-card__main">
          <div class="order-card__head">
            <span class="order-card__name">{{ o.specName }}</span>
            <span class="order-card__qty">×{{ formatQuantity(o.quantity) }}</span>
          </div>
          <div class="order-card__dates">
            <span>提交 {{ o.submitDate || '—' }}</span>
            <ChevronRightIcon class="order-card__arrow-sm" />
            <span :class="{ 'is-urgent': o.deliveryDate && o.deliveryDate < todayStr }">
              交货 {{ o.deliveryDate || '—' }}
            </span>
          </div>
        </div>
        <button class="order-card__edit" title="长按卡片也可修改订单量" @click.stop="openEdit(o)"><EditIcon /></button>
        <button class="order-card__del" @click="onDelete(o, $event)"><DeleteIcon /></button>
        <ChevronRightIcon class="order-card__arrow" />
      </li>
    </ul>

    <!-- 长按 / 编辑按钮触发的订单量修改 -->
    <t-dialog
      v-model:visible="editVisible"
      header="修改订单量"
      :confirm-btn="{ content: '保存', theme: 'primary', loading: editSaving }"
      :close-on-overlay-click="!editSaving"
      @confirm="saveEdit"
    >
      <p class="edit-dialog__spec">{{ editTarget ? specNames[editTarget.screwSpecId] : '' }}</p>
      <t-input v-model="editQty" type="number" label="数量" placeholder="输入新的订单量" clearable />
    </t-dialog>
  </div>
</template>

<style scoped>
.orders {
  min-height: 100%;
  background: var(--bg);
  padding-bottom: calc(4.5rem + var(--safe-bottom));
}

.orders__add {
  padding: 0.3rem 0.7rem;
  border: none;
  border-radius: 999px;
  background: var(--brand);
  color: #fff;
  font-size: 0.85rem;
  font-weight: 600;
  cursor: pointer;
}

.orders__syncing {
  margin: 0 1rem;
  padding: 0.5rem 0.8rem;
  border-radius: 10px;
  background: var(--brand-lighter);
  font-size: 0.82rem;
  color: var(--brand);
}

.orders__list {
  list-style: none;
  padding: 0.75rem 1rem 1rem;
  display: flex;
  flex-direction: column;
  gap: 0.75rem;
}

.order-card {
  display: flex;
  align-items: center;
  gap: 0.6rem;
  padding: 0.9rem 1rem;
  border: 1px solid var(--border);
  border-radius: 14px;
  background: var(--card);
  cursor: pointer;
}

.order-card:active {
  transform: scale(0.99);
}

.order-card__main {
  flex: 1;
  min-width: 0;
}

.order-card__head {
  display: flex;
  align-items: baseline;
  gap: 0.55rem;
}

.order-card__name {
  font-size: 1.1rem;
  font-weight: 700;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.order-card__qty {
  flex-shrink: 0;
  font-size: 0.9rem;
  font-weight: 600;
  color: var(--brand);
  background: var(--brand-lighter);
  padding: 0.1rem 0.55rem;
  border-radius: 999px;
}

.order-card__dates {
  display: flex;
  align-items: center;
  gap: 0.35rem;
  margin-top: 0.4rem;
  font-size: 0.82rem;
  color: var(--text-secondary);
}

/* 交货日期已过：标红提醒 */
.order-card__dates .is-urgent {
  color: var(--danger);
  font-weight: 600;
}

.order-card__arrow-sm {
  font-size: 0.85rem;
  color: var(--text-muted);
}

.order-card__del {
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 2rem;
  height: 2rem;
  border: none;
  border-radius: 8px;
  background: transparent;
  color: var(--danger);
  font-size: 1.05rem;
  cursor: pointer;
}

.order-card__edit {
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 2rem;
  height: 2rem;
  border: none;
  border-radius: 8px;
  background: transparent;
  color: var(--brand);
  font-size: 1.05rem;
  cursor: pointer;
}

.edit-dialog__spec {
  margin: 0 0 0.75rem;
  font-size: 0.95rem;
  font-weight: 600;
  color: var(--text-primary);
}

.order-card__arrow {
  flex-shrink: 0;
  color: var(--text-muted);
  font-size: 1.1rem;
}
</style>
