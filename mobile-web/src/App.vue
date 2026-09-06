<script setup lang="ts">
import { computed } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { HomeIcon, ViewListIcon, UserIcon, PinIcon, LayersIcon, CloudUploadIcon } from 'tdesign-icons-vue-next'
import { usePendingOps } from './composables/usePendingOps'

const route = useRoute()
const router = useRouter()
const { pending } = usePendingOps()

// 底部 Tab：首页 / 螺丝 / 冲头 / 牙板 / 更多
const tabs = [
  { path: '/home', label: '首页', icon: HomeIcon },
  { path: '/screw-spec', label: '螺丝', icon: ViewListIcon },
  { path: '/punch', label: '冲头', icon: PinIcon },
  { path: '/die', label: '牙板', icon: LayersIcon },
  { path: '/more', label: '更多', icon: UserIcon },
]

const showTabBar = computed(() => {
  // 底部 Tab 在所有页面常驻（仅登录页隐藏），保证业务页也能一键回到首页/螺丝/更多
  if (route.path === '/login') return false
  return true
})
</script>

<template>
  <div class="app-shell">
    <router-view v-slot="{ Component }">
      <transition name="page">
        <component :is="Component" />
      </transition>
    </router-view>

    <!-- 待同步常驻横幅：只要有变更未上云就一直可见，点击去同步页补推——错误状态不能只靠一次性 toast -->
    <button
      v-if="showTabBar && pending > 0"
      class="pending-banner"
      @click="router.push('/more')"
    >
      <CloudUploadIcon class="pending-banner__icon" />
      <span class="pending-banner__text">有 {{ pending }} 条变更仅保存在本机，尚未同步到云端</span>
      <span class="pending-banner__action">去同步</span>
    </button>

    <nav v-if="showTabBar" class="m-tabbar">
      <router-link
        v-for="t in tabs"
        :key="t.path"
        :to="t.path"
        class="m-tabbar__item"
        :class="{ 'is-active': route.path.startsWith(t.path) }"
      >
        <component :is="t.icon" class="m-tabbar__icon" />
        <span class="m-tabbar__label">{{ t.label }}</span>
      </router-link>
    </nav>
  </div>
</template>

<style scoped>
.app-shell {
  min-height: 100%;
  min-height: 100dvh;
  position: relative;
  /* 转场期间进/出页面都绝对定位，互不撑高，避免 sticky navbar 被顶动 */
  isolation: isolate;
}

/* 所有页面根（含无 .m-page 包裹的列表页 .screw/.punch/.die）统一占满视口，
   否则缺少 .m-page 的页面在转场时会高度塌缩，顶动 sticky navbar 造成切换晃动。
   注意必须排除 fixed 元素：.pending-banner / .m-tabbar 都是 .app-shell 直接子节点，
   一旦被 min-height:100dvh 命中就会变成固定定位的整屏巨卡（顶部顶出视口、盖住全站）。 */
.app-shell > :not(.m-tabbar):not(.pending-banner) {
  min-height: 100%;
  min-height: 100dvh;
}

/* 转场期间页面脱离文档流，互相重叠淡入淡出（无位移，不晃动 navbar） */
.page-enter-active,
.page-leave-active {
  transition: opacity 0.16s ease;
}
.page-enter-from,
.page-leave-to {
  opacity: 0;
}
.page-leave-active {
  position: absolute;
  inset: 0;
  width: 100%;
}

.m-tabbar {
  position: fixed;
  left: 0;
  right: 0;
  bottom: 0;
  display: flex;
  background: var(--card);
  border-top: 1px solid var(--border);
  padding-bottom: var(--safe-bottom);
  z-index: 100;
}

/* 待同步常驻横幅：悬在底部 Tab 上方，未清零期间一直可见 */
.pending-banner {
  position: fixed;
  left: 0.75rem;
  right: 0.75rem;
  bottom: calc(4.5rem + var(--safe-bottom));
  z-index: 99;
  min-height: 0; /* 防误命中通用 min-height:100dvh 规则变成整屏巨卡 */
  display: flex;
  align-items: center;
  gap: 0.5rem;
  padding: 0.55rem 0.85rem;
  border: 1px solid var(--warning);
  border-radius: 12px;
  background: var(--warning-light);
  color: var(--warning);
  font-size: 0.82rem;
  text-align: left;
  cursor: pointer;
}

.pending-banner__icon {
  flex-shrink: 0;
  font-size: 1.1rem;
}

.pending-banner__text {
  flex: 1;
  min-width: 0;
  font-weight: 600;
}

.pending-banner__action {
  flex-shrink: 0;
  font-weight: 700;
  text-decoration: underline;
}

.m-tabbar__item {
  flex: 1;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 0.1rem;
  padding: 0.45rem 0 0.35rem;
  color: var(--text-muted);
  text-decoration: none;
  transition: color 0.15s;
}

.m-tabbar__item.is-active {
  color: var(--brand);
}

.m-tabbar__icon {
  font-size: 1.5rem;
  line-height: 1;
}

.m-tabbar__label {
  font-size: 0.8rem;
  font-weight: 500;
}
</style>
