<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { ViewListIcon, PinIcon, LayersIcon, CartIcon, ChatIcon, ChevronRightIcon, CutIcon, SwapIcon, TemplateIcon, AlignTopIcon } from 'tdesign-icons-vue-next'
import { useAuthSession } from '../composables/useAuthSession'
import { useSyncRefresh } from '../composables/useSyncRefresh'
import { getTableRows } from '../api/cache'
import { webCalculateAllStock } from '../api/stock'

const router = useRouter()
const { email, loggedIn } = useAuthSession()

const now = new Date()
const dateText = `${now.getMonth() + 1}月${now.getDate()}日 周${'日一二三四五六'[now.getDay()]}`
const greeting = computed(() => {
  const h = new Date().getHours()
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
    const [screw, punch, die, stock] = await Promise.all([
      getTableRows('螺丝规格表'),
      getTableRows('冲头信息表'),
      getTableRows('牙板信息表'),
      webCalculateAllStock(),
    ])
    const flat = Object.values(stock).flat()
    counts.value = {
      screw: screw.length,
      punch: punch.length,
      die: die.length,
      invTotal: flat.length,
      invNeed: flat.filter((r) => r.status === '需入库').length,
    }
  } catch (e) {
    console.error('[home] 卡片统计加载失败', e)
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
