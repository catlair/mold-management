<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { ViewListIcon, PinIcon, LayersIcon, CartIcon, ChatIcon, ChevronRightIcon, CutIcon, SwapIcon, TemplateIcon, AlignTopIcon } from 'tdesign-icons-vue-next'
import { useAuthSession } from '../composables/useAuthSession'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import { useSyncing } from '../composables/useSyncing'
import { getTableRows } from '../api/cache'
import { webCalculateAllStock } from '../api/stock'
import { formatQuantity } from '../utils/quantity'

const router = useRouter()
const { email, loggedIn } = useAuthSession()
const { syncing } = useSyncing()

// 日期每分钟刷新：常驻 PWA 跨天/跨日不更新（此前固定在 setup 时刻）
const now = ref(new Date())
let clockTimer = 0
onMounted(() => {
  clockTimer = window.setInterval(() => (now.value = new Date()), 60_000)
})
onBeforeUnmount(() => clearInterval(clockTimer))
const dateText = computed(
  () => `${now.value.getMonth() + 1}月${now.value.getDate()}日 周${'日一二三四五六'[now.value.getDay()]}`,
)
const greeting = computed(() => {
  const h = now.value.getHours()
  if (h < 6) return '夜深了'
  if (h < 12) return '早上好'
  if (h < 14) return '中午好'
  if (h < 18) return '下午好'
  return '晚上好'
})

const accountName = computed(() => {
  if (!loggedIn.value || !email.value) return '未登录'
  return email.value.replace('@mold.local', '')
})

const entries = [
  { path: '/screw-spec', label: '螺丝规格', desc: '规格 · 公差 · 附件', icon: ViewListIcon, color: '#3D6FE0' },
  { path: '/punch', label: '冲头', desc: '记录 · 出入库', icon: PinIcon, color: '#7C5CE0' },
  { path: '/die', label: '牙板', desc: '记录 · 出入库', icon: LayersIcon, color: '#2F9E57' },
  { path: '/inventory', label: '库存', desc: '库存汇总 · 预警', icon: CartIcon, color: '#D98E04' },
]

const secondaryEntries = [
  { path: '/agent', label: 'AI 助手', desc: '自然语言管理数据', icon: ChatIcon, color: '#0052D9' },
  { path: '/business/belt', label: '皮带', desc: '记录 · 出入库', icon: SwapIcon, color: '#667085' },
  { path: '/business/main-mold', label: '主模具', desc: '记录 · 出入库', icon: TemplateIcon, color: '#B0653A' },
  { path: '/business/scissor', label: '剪刀', desc: '记录 · 出入库', icon: CutIcon, color: '#2F8FA0' },
  { path: '/business/upper-punch', label: '上冲', desc: '记录 · 出入库', icon: AlignTopIcon, color: '#7C5CE0' },
]

// 首页卡片数据量统计：读本地持库行数；库存为实时计算（在库种类 / 需入库）。
const counts = ref({ screw: 0, punch: 0, die: 0, invTotal: 0, invNeed: 0 })

// 最近订单：按提交日期倒序取前 5 条，点击跳对应螺丝规格详情
interface RecentOrder {
  id: string
  screwSpecId: string
  specName: string
  quantity: string
  submitDate: string
  deliveryDate: string
}
const recentOrders = ref<RecentOrder[]>([])
// 首屏本地库读取期间显示加载态，避免被误认为「暂无订单」
const ordersLoading = ref(true)

function goOrderSpec(o: RecentOrder) {
  router.push(`/screw-spec/${encodeURIComponent(o.screwSpecId)}`)
}

function countText(path: string): string {
  switch (path) {
    case '/screw-spec':
      return counts.value.screw > 0 ? `${counts.value.screw} 条规格` : ''
    case '/punch':
      return counts.value.punch > 0 ? `${counts.value.punch} 条记录` : ''
    case '/die':
      return counts.value.die > 0 ? `${counts.value.die} 条记录` : ''
    case '/inventory':
      return counts.value.invTotal > 0
        ? `在库 ${counts.value.invTotal} 种${counts.value.invNeed > 0 ? ` · 需入库 ${counts.value.invNeed}` : ''}`
        : ''
    default:
      return ''
  }
}

async function loadData() {
  try {
    const [screw, punch, die, stock, rawOrders] = await Promise.all([
      getTableRows('螺丝规格表'),
      getTableRows('冲头信息表'),
      getTableRows('牙板信息表'),
      webCalculateAllStock(),
      getTableRows('最近订单'),
    ])
    const flat = Object.values(stock).flat()
    counts.value = {
      screw: screw.length,
      punch: punch.length,
      die: die.length,
      invTotal: flat.length,
      invNeed: flat.filter((r) => r.status === '需入库').length,
    }
    const specNames = new Map(screw.map((s: any) => [String(s.id), s.name ? String(s.name) : `#${s.id}`]))
    recentOrders.value = (rawOrders as any[])
      .map((o) => ({
        id: String(o.id),
        screwSpecId: String(o.screwSpecId ?? ''),
        specName: specNames.get(String(o.screwSpecId)) ?? `#${o.screwSpecId}`,
        quantity: String(o.quantity ?? ''),
        submitDate: String(o.submitDate ?? ''),
        deliveryDate: String(o.deliveryDate ?? ''),
      }))
      .sort((a, b) => (a.submitDate < b.submitDate ? 1 : a.submitDate > b.submitDate ? -1 : 0))
      .slice(0, 5)
  } catch (e) {
    console.error('[home] 首页数据加载失败', e)
  } finally {
    ordersLoading.value = false
  }
}

useSyncRefresh(loadData)
onMounted(loadData)

function go(path: string) {
  router.push(path)
}
</script>

<template>
  <div class="m-page home">
    <section class="home__hero">
      <div class="home__hero-top">
        <div>
          <p class="home__date">{{ dateText }}</p>
          <p class="home__greeting">{{ greeting }}，{{ accountName }}</p>
        </div>
        <div
          class="home__badge"
          :class="loggedIn ? 'is-online' : 'is-tappable'"
          @click="!loggedIn && go('/login')"
        >
          {{ loggedIn ? '已登录' : '去登录' }}
        </div>
      </div>
      <p class="home__slogan">模具配件，一手掌握</p>
    </section>

    <section class="home__section">
      <h2 class="home__section-title">业务入口</h2>
      <div class="home__grid">
        <button
          v-for="e in entries"
          :key="e.path"
          class="entry-card"
          :style="{ '--entry-color': e.color }"
          @click="go(e.path)"
        >
          <span class="entry-card__icon"><component :is="e.icon" /></span>
          <span class="entry-card__label">{{ e.label }}</span>
          <span class="entry-card__desc">{{ e.desc }}</span>
          <span v-if="countText(e.path)" class="entry-card__count">{{ countText(e.path) }}</span>
        </button>
      </div>

      <button v-for="e in secondaryEntries" :key="e.path" class="entry-row" @click="go(e.path)">
        <span class="entry-row__icon" :style="{ color: e.color }"><component :is="e.icon" /></span>
        <span class="entry-row__body">
          <span class="entry-row__label">{{ e.label }}</span>
          <span class="entry-row__desc">{{ e.desc }}</span>
        </span>
        <ChevronRightIcon class="entry-row__arrow" />
      </button>
    </section>

    <!-- 最近订单：点击行跳对应螺丝规格详情；右上新增/全部入口 -->
    <section class="home__section home__section--orders">
      <div class="home__section-head">
        <h2 class="home__section-title">最近订单</h2>
        <div class="home__section-actions">
          <!-- 同步进行中提示：本地先显示的数据可能随后被云端结果更新 -->
          <span v-if="syncing && !ordersLoading" class="home__syncing">同步中…</span>
          <button class="home__link" @click="go('/order/new')">新增</button>
          <button class="home__link" @click="go('/orders')">全部 ›</button>
        </div>
      </div>
      <p v-if="ordersLoading" class="orders-empty">订单加载中…</p>
      <p v-else-if="!recentOrders.length" class="orders-empty">暂无订单</p>
      <ul v-else class="orders-mini">
        <li v-for="o in recentOrders" :key="o.id" class="orders-mini__item" @click="goOrderSpec(o)">
          <span class="orders-mini__name">{{ o.specName }}</span>
          <span class="orders-mini__qty">×{{ formatQuantity(o.quantity) }}</span>
          <span class="orders-mini__dates">{{ o.submitDate || '—' }} → {{ o.deliveryDate || '—' }}</span>
          <ChevronRightIcon class="orders-mini__arrow" />
        </li>
      </ul>
    </section>
  </div>
</template>

<style scoped>
.home {
  padding-bottom: calc(4.5rem + var(--safe-bottom));
}

.home__hero {
  margin: 0 1rem;
  margin-top: 1rem;
  padding: 1.25rem 1.25rem 1.15rem;
  border-radius: 18px;
  color: #fff;
  background: linear-gradient(135deg, var(--brand) 0%, var(--brand-light) 60%, #6b9bff 100%);
  box-shadow: 0 8px 24px rgba(61, 111, 224, 0.3);
}

.home__hero-top {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 0.75rem;
}

.home__date {
  font-size: 0.9rem;
  opacity: 0.85;
}

.home__greeting {
  margin-top: 0.25rem;
  font-size: 1.45rem;
  font-weight: 700;
  letter-spacing: 0.02em;
}

.home__badge {
  flex-shrink: 0;
  padding: 0.3rem 0.7rem;
  border-radius: 999px;
  font-size: 0.8rem;
  font-weight: 500;
  background: rgba(255, 255, 255, 0.22);
}

.home__badge.is-online {
  background: rgba(255, 255, 255, 0.32);
}

.home__badge.is-tappable {
  background: #fff;
  color: var(--brand);
  font-weight: 600;
  cursor: pointer;
}

.home__slogan {
  margin-top: 0.55rem;
  font-size: 0.95rem;
  opacity: 0.9;
  letter-spacing: 0.06em;
}

.home__section {
  padding: 1.25rem 1rem;
}

.home__section-title {
  margin-bottom: 0.85rem;
  font-size: 1.1rem;
  font-weight: 600;
  color: var(--text-primary);
}

/* 最近订单区块标题行：标题居左，操作按钮居右 */
.home__section--orders {
  padding-top: 0;
}

.home__section-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
}

.home__section-head .home__section-title {
  margin-bottom: 0.85rem;
}

.home__section-actions {
  display: flex;
  gap: 0.9rem;
  margin-bottom: 0.85rem;
}

.home__link {
  border: none;
  background: transparent;
  padding: 0;
  font-size: 0.88rem;
  font-weight: 600;
  color: var(--brand);
  cursor: pointer;
}

.home__syncing {
  font-size: 0.8rem;
  color: var(--text-muted);
}

.orders-empty {
  padding: 0.4rem 0 0.8rem;
  font-size: 0.88rem;
  color: var(--text-muted);
}

.orders-mini {
  list-style: none;
  display: flex;
  flex-direction: column;
  gap: 0.55rem;
}

.orders-mini__item {
  display: flex;
  align-items: center;
  gap: 0.6rem;
  padding: 0.75rem 0.95rem;
  border: 1px solid var(--border);
  border-radius: 12px;
  background: var(--card);
  cursor: pointer;
}

.orders-mini__item:active {
  background: var(--bg);
}

.orders-mini__name {
  flex-shrink: 1;
  min-width: 0;
  font-size: 1rem;
  font-weight: 600;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.orders-mini__qty {
  flex-shrink: 0;
  font-size: 0.8rem;
  font-weight: 600;
  color: var(--brand);
  background: var(--brand-lighter);
  padding: 0.08rem 0.5rem;
  border-radius: 999px;
}

.orders-mini__dates {
  flex: 1;
  text-align: right;
  font-size: 0.78rem;
  color: var(--text-secondary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.orders-mini__arrow {
  flex-shrink: 0;
  font-size: 1rem;
  color: var(--text-muted);
}

.home__grid {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 0.85rem;
}

.entry-card {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 0.3rem;
  padding: 1.1rem 1rem;
  border: 1px solid var(--border);
  border-radius: 16px;
  background: var(--card);
  text-align: left;
  cursor: pointer;
  transition:
    transform 0.1s,
    box-shadow 0.15s;
}

.entry-card:active {
  transform: scale(0.98);
}

.entry-card__icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 2.75rem;
  height: 2.75rem;
  border-radius: 12px;
  font-size: 1.5rem;
  color: var(--entry-color);
  background: color-mix(in srgb, var(--entry-color) 14%, transparent);
  margin-bottom: 0.25rem;
}

.entry-card__label {
  font-size: 1.15rem;
  font-weight: 600;
  color: var(--text-primary);
}

.entry-card__desc {
  font-size: 0.82rem;
  color: var(--text-secondary);
}

.entry-card__count {
  margin-top: 0.15rem;
  padding: 0.2rem 0.55rem;
  border-radius: 999px;
  font-size: 0.78rem;
  font-weight: 600;
  color: var(--entry-color);
  background: color-mix(in srgb, var(--entry-color) 10%, transparent);
}

.entry-row {
  display: flex;
  align-items: center;
  gap: 0.85rem;
  width: 100%;
  margin-top: 0.85rem;
  padding: 1rem 1.1rem;
  border: 1px solid var(--border);
  border-radius: 16px;
  background: var(--card);
  text-align: left;
  cursor: pointer;
}

.entry-row__icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 2.6rem;
  height: 2.6rem;
  border-radius: 12px;
  font-size: 1.4rem;
  background: var(--bg);
  flex-shrink: 0;
}

.entry-row__body {
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 0.15rem;
}

.entry-row__label {
  font-size: 1.1rem;
  font-weight: 600;
  color: var(--text-primary);
}

.entry-row__desc {
  font-size: 0.82rem;
  color: var(--text-secondary);
}

.entry-row__arrow {
  color: var(--text-muted);
  font-size: 1.2rem;
}
</style>
