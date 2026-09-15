<template>
  <t-layout class="app-container">
    <t-aside :width="isCollapse ? '56px' : '180px'" class="app-aside" :class="{ 'is-collapsed': isCollapse }">
      <div class="search-wrapper" :class="{ 'search-collapsed': isCollapse }">
        <GlobalSearch :collapsed="isCollapse" />
      </div>
      <t-menu
        :value="activeMenu"
        :collapsed="isCollapse"
        theme="light"
        class="app-menu"
        :width="[180, 56]"
        expand-mutex
      >
        <template #logo>
        </template>
        <t-menu-item value="/screw-spec" to="/screw-spec">
          <template #icon><t-icon name="document-update" /></template>
          螺丝规格
        </t-menu-item>
        <t-menu-item value="/punch" to="/punch">
          <template #icon><t-icon name="pin" /></template>
          冲头管理
        </t-menu-item>
        <t-menu-item value="/die" to="/die">
          <template #icon><t-icon name="grid-view" /></template>
          牙板管理
        </t-menu-item>
        <t-menu-item value="/belt" to="/belt">
          <template #icon><t-icon name="link" /></template>
          皮带管理
        </t-menu-item>
        <t-menu-item value="/main-mold" to="/main-mold">
          <template #icon><t-icon name="view-module" /></template>
          主模具管理
        </t-menu-item>
        <t-menu-item value="/scissor" to="/scissor">
          <template #icon><t-icon name="cut" /></template>
          剪刀管理
        </t-menu-item>
        <t-menu-item value="/upper-punch" to="/upper-punch">
          <template #icon><t-icon name="arrow-up" /></template>
          上冲管理
        </t-menu-item>
        <t-menu-item value="/profile" to="/profile">
          <template #icon><t-icon name="user" /></template>
          个人中心
        </t-menu-item>
        <t-submenu value="system" title="系统管理">
          <template #icon><t-icon name="setting" /></template>
          <t-menu-item value="/configuration-management" to="/configuration-management">
            <template #icon><t-icon name="control-platform" /></template>
            配置管理
          </t-menu-item>
          <t-menu-item value="/settings" to="/settings">
            <template #icon><t-icon name="cloud" /></template>
            数据与备份
          </t-menu-item>
          <t-menu-item value="/operation-log" to="/operation-log">
            <template #icon><t-icon name="history" /></template>
            操作日志
          </t-menu-item>
        </t-submenu>
        <t-submenu value="tools" title="工具箱">
          <template #icon><t-icon name="tools" /></template>
          <t-menu-item value="/box-label" to="/box-label">
            <template #icon><t-icon name="ticket" /></template>
            包装箱标识
          </t-menu-item>
          <t-menu-item value="/agent" to="/agent">
            <template #icon><t-icon name="chat" /></template>
            AI 助手
          </t-menu-item>
        </t-submenu>
      </t-menu>
      <ThemeToggle :collapsed="isCollapse" />
      <button
        class="collapse-btn"
        type="button"
        :aria-label="isCollapse ? '展开侧边栏' : '收起侧边栏'"
        :title="isCollapse ? '展开侧边栏' : '收起侧边栏'"
        @click="isCollapse = !isCollapse"
      >
        <t-icon :name="isCollapse ? 'chevron-right' : 'chevron-left'" />
      </button>
    </t-aside>
    <t-content class="app-main">
      <!-- 启动后自动从云端同步数据的全局提示：避免用户误以为需手动点击同步 -->
      <transition name="sync-bar-fade">
        <div v-if="syncBar.visible" class="sync-bar" :class="`sync-bar--${syncBar.status}`" role="status" aria-live="polite">
          <t-icon v-if="syncBar.status === 'syncing'" name="loading" class="sync-bar-spin" />
          <t-icon v-else-if="syncBar.status === 'done'" name="check-circle-filled" class="sync-bar-icon" />
          <t-icon v-else name="error-circle-filled" class="sync-bar-icon" />
          <span class="sync-bar-text">{{ syncBar.message }}</span>
        </div>
      </transition>
      <!-- 更新小提示条：同版本已忽略过大弹窗后，后续启动仅显示此小提示，不打扰 -->
      <transition name="sync-bar-fade">
        <div v-if="updateDownloadState.active || updateBanner.visible" class="sync-bar sync-bar--update" role="status" aria-live="polite">
          <t-icon name="system-update" class="sync-bar-icon" />
          <template v-if="updateDownloadState.active">
            <span class="sync-bar-text">
              正在更新到 v{{ updateDownloadState.version }} ·
              {{ updateDownloadState.percent >= 0 ? updateDownloadState.percent.toFixed(0) + '%' : formatUpdateSize(updateDownloadState.downloaded) }}<template v-if="updateDownloadState.total"> / {{ formatUpdateSize(updateDownloadState.total) }}</template>
            </span>
            <div :style="{ flex: '1', maxWidth: '220px', height: '6px', background: 'rgba(255,255,255,.35)', borderRadius: '3px', overflow: 'hidden' }">
              <div :style="{ height: '100%', width: Math.max(2, updateDownloadState.percent) + '%', background: '#fff', borderRadius: '3px', transition: 'width .2s ease' }"></div>
            </div>
          </template>
          <template v-else>
            <span class="sync-bar-text">发现新版本 v{{ updateBanner.version }}</span>
            <t-button size="small" theme="primary" variant="text" @click="handleBannerUpdate">立即更新</t-button>
            <t-button size="small" variant="text" @click="hideUpdateBanner">忽略</t-button>
          </template>
        </div>
      </transition>
      <router-view v-slot="{ Component }">
        <transition name="fade-slide" mode="out-in">
          <keep-alive include="Agent">
            <component :is="Component" />
          </keep-alive>
        </transition>
      </router-view>
    </t-content>

    <!-- 全局全屏退出按钮（所有页面共用） -->
    <t-button v-if="isFullscreen" class="fullscreen-exit-btn" theme="danger" shape="circle" @click="toggleFullscreen">
      <template #icon><t-icon name="close" size="20px" /></template>
    </t-button>
  </t-layout>
</template>

<script setup lang="ts">
import { ref, computed, onMounted, onBeforeUnmount, provide } from 'vue'
import { useRoute } from 'vue-router'
import { listen, type UnlistenFn } from '@tauri-apps/api/event'
import GlobalSearch from './components/GlobalSearch.vue'
import ThemeToggle from './components/ThemeToggle.vue'
import { useFullscreen } from './composables/useFullscreen'
import { updateBanner, updateDownloadState, checkAndPrompt, hideUpdateBanner, applyUpdate } from './composables/useUpdater'
import { checkForUpdates } from './utils/updater'
import { isTauriEnvironment } from './api'
import { notifyDataSynced } from './composables/useSyncRefresh'
import { initWebAutoBackup } from './api/web/autoBackup'
import { MessagePlugin } from 'tdesign-vue-next'
import { notifyAppReady, checkAndApplyHotUpdate } from './utils/hotUpdate'

// 全屏能力全局注入：页面通过 inject 获取，无需各自实现
const { isFullscreen, toggleFullscreen } = useFullscreen()
provide('fullscreen', { isFullscreen, toggleFullscreen })

const route = useRoute()
const activeMenu = computed(() => route.path)
const isCollapse = ref(false)
// 侧栏宽度提供给应用内覆盖层（如附件预览），使其精确铺满主内容区域
provide('appSidebarWidth', computed(() => isCollapse.value ? 56 : 180))

// 更新下载大小格式化（提示条展示 MB）
function formatUpdateSize(bytes: number): string {
  if (!bytes || bytes <= 0) return '0 MB'
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`
}

onMounted(() => {
  const loading = document.getElementById('app-loading')
  if (loading) {
    loading.style.transition = 'opacity 0.3s ease'
    loading.style.opacity = '0'
    setTimeout(() => loading.remove(), 300)
  }
  // 启动后静默检查更新（后台异步，不阻塞首屏；仅 Tauri 环境）。
  checkAndPrompt(true)
  // 前端热更（OTA）：挂载即提交健康确认（坏包回滚依据）；8s 后静默检查下载，下次冷启动生效。
  // 静默仅针对 UI —— 结果与失败原因一律写入控制台，避免热更被拒/失败时完全无迹可寻。
  if (isTauriEnvironment()) {
    void notifyAppReady()
    setTimeout(() => {
      checkAndApplyHotUpdate()
        .then((outcome) => {
          if (outcome.status === 'staged' || outcome.status === 'alreadyStaged') {
            MessagePlugin.success(`新版本${outcome.version ? ` v${outcome.version}` : ''}已下载，重启应用后生效`)
          } else {
            console.info('[hot-update] 启动检查未提供更新:', outcome)
          }
        })
        .catch((error) => {
          console.warn('[hot-update] 通道失败（不影响完整版更新通道）:', error)
        })
    }, 8000)
  }
  // Web 端：启动 IndexedDB 自动备份（首轮同步成功后创建启动备份 + 定时备份）。
  if (!isTauriEnvironment()) initWebAutoBackup()
})

// 启动后自动从云端同步数据时，Rust 侧会广播 sync-status 事件。
// 这里展示全局「正在同步」提示，同步完成/跳过后自动隐藏或转为短暂成功提示，
// 避免用户误以为需要手动点击同步（与移动端登录后自动加载提示一致）。
const syncBar = ref<{ visible: boolean; status: 'syncing' | 'done' | 'skipped' | 'error'; message: string }>({
  visible: false,
  status: 'syncing',
  message: '正在从云端同步数据…',
})
let syncHideTimer: ReturnType<typeof setTimeout> | null = null
let unlistenSync: UnlistenFn | null = null
// Web 分支：监听 sync.ts 广播的自定义事件（mold:sync-status），复用同一 sync-bar。
const onWebSyncStatus = ((e: Event) => {
  const detail = (e as CustomEvent).detail as { status?: string; message?: string } | undefined
  applySyncStatus(detail?.status ?? 'error', detail?.message ?? '')
}) as EventListener

function applySyncStatus(status: string, message: string) {
  if (syncHideTimer) {
    clearTimeout(syncHideTimer)
    syncHideTimer = null
  }
  if (status === 'syncing') {
    syncBar.value = { visible: true, status: 'syncing', message: message || '正在从云端同步数据…' }
  } else if (status === 'done') {
    // 成功：保留 2.5 秒再淡出，让用户看到「已同步」反馈。
    syncBar.value = { visible: true, status: 'done', message: message || '已从云端同步数据' }
    syncHideTimer = setTimeout(() => { syncBar.value.visible = false }, 2500)
  } else {
    // skipped / error：保留 4 秒再淡出，避免一闪而过看不清。
    syncBar.value = { visible: true, status: status as any, message: message || '同步未完成' }
    syncHideTimer = setTimeout(() => { syncBar.value.visible = false }, 4000)
  }
}

async function setupSyncListener() {
  // Web 分支：监听 sync.ts 广播的 mold:sync-status。
  window.addEventListener('mold:sync-status', onWebSyncStatus)
  try {
    unlistenSync = await listen<{ status: string; message: string }>('sync-status', (event) => {
      applySyncStatus(event.payload.status, event.payload.message)
      // 启动自动同步完成 → 转发为浏览器事件，让当前挂载的列表页重载本地库。
      // Rust 侧只 emit Tauri 事件 sync-status，而列表页的自动刷新（useSyncRefresh）监听的是
      // mold:data-synced，此前两者不通：同步成功写入本地库后界面仍停在同步前的旧数据
      // （用户实测：提示同步 100+ 条，列表只显示几条）。
      if (event.payload.status === 'done') notifyDataSynced()
    })
  } catch {
    // Web 环境下无 Tauri 事件，静默忽略。
  }
}

onMounted(setupSyncListener)
onBeforeUnmount(() => {
  if (syncHideTimer) clearTimeout(syncHideTimer)
  window.removeEventListener('mold:sync-status', onWebSyncStatus)
  unlistenSync?.()
})

// 小提示条「立即更新」：重新完整走一次检查（避免用旧 info 更新到被跳过的版本）。
async function handleBannerUpdate() {
  hideUpdateBanner()
  const info = await checkForUpdates()
  if (info) applyUpdate(info)
}
</script>

<style>
:root {
  color-scheme: light;
  /* TDesign 品牌主色（浅色模式） */
  --td-brand-color: #0052d9;
  --td-brand-color-1: #e8f3ff;
  --td-brand-color-2: #d9e1ff;
  --td-brand-color-3: #94ddff;
  --td-brand-color-4: #6e9fff;
  --td-brand-color-5: #366ef4;
  --td-brand-color-6: #0052d9;
  --td-brand-color-7: #0047b8;
  --td-brand-color-8: #00338a;
  --td-brand-color-9: #001f61;
  --td-brand-color-10: #001043;
  --td-brand-color-focused: #d9e1ff;
  --td-brand-color-hover: #366ef4;
  --td-brand-color-active: #0052d9;
  --td-brand-color-light: #d9e1ff;
  --td-brand-color-light-hover: #e8f3ff;
  --td-brand-color-dark: #0047b8;
  --td-brand-color-disabled: #d9e1ff;
  /* TDesign 基础色（浅色） */
  --td-bg-color-container: #ffffff;
  --td-bg-color-page: #f5f6f7;
  --td-bg-color-container-hover: #f3f5fa;
  --td-bg-color-container-active: #eef1f6;
  --td-bg-color-secondarycontainer: #f5f6f7;
  --td-bg-color-secondarycontainer-hover: #eef0f3;
  --td-bg-color-secondarycontainer-active: #e6e9ef;
  --td-text-color-primary: #1d2735;
  --td-text-color-secondary: #667085;
  --td-text-color-placeholder: #8a94a4;
  --td-border-level-1-color: #dfe4ea;
  --td-border-level-2-color: #cdd4dd;
  --td-error-color: #e34d59;
  --td-success-color: #00a870;
  --td-warning-color: #ed7b2f;
  --primary: #315ea8;
  --primary-light: #4774bc;
  /* 表格列高亮统一色（浅蓝，与行悬停/斑马纹同色系但更深一档，便于区分） */
  --col-hl-bg: #e3edfb;
  --col-hl-header-bg: #d6e4f9;
  /* 行悬停色：带蓝调的浅灰，比斑马纹(#f5f6f7)深、比列高亮浅，三者可分辨 */
  --row-hl-bg: #eaf0f7;
  --sidebar-bg: #eef1f5;
  --sidebar-hover: #e1e6ed;
  --sidebar-active: rgba(49, 94, 168, 0.12);
  --sidebar-text: #485365;
  --sidebar-text-active: var(--primary);
  --bg: #f4f6f8;
  --card-bg: #ffffff;
  --surface-muted: #f8fafc;
  --surface-hover: #eef3f8;
  --table-stripe-bg: #fafafa;
  --switch-off-bg: #aab3c0;
  --switch-disabled-bg: #d8dde4;
  --text-primary: #1d2735;
  --text-secondary: #667085;
  --text-muted: #8a94a4;
  --border: #e7eaf0;
  --border-strong: #cdd4dd;
  --focus-ring: #315ea8;
  --scrollbar-track: #edf0f4;
  --scrollbar-thumb: #aab3c0;
  --scrollbar-thumb-hover: #7f8a99;
  --shadow-card: 0 1px 3px rgba(23, 34, 51, 0.06), 0 10px 28px rgba(23, 34, 51, 0.04);
}

:root.dark {
  color-scheme: dark;
  /* TDesign 品牌主色（暗色模式） */
  --td-brand-color: #366ef4;
  --td-brand-color-1: #001043;
  --td-brand-color-2: #001f61;
  --td-brand-color-3: #00338a;
  --td-brand-color-4: #0047b8;
  --td-brand-color-5: #0052d9;
  --td-brand-color-6: #366ef4;
  --td-brand-color-7: #6e9fff;
  --td-brand-color-8: #94ddff;
  --td-brand-color-9: #d9e1ff;
  --td-brand-color-10: #e8f3ff;
  --td-brand-color-focused: #00338a;
  --td-brand-color-hover: #0052d9;
  --td-brand-color-active: #366ef4;
  --td-brand-color-light: #001f61;
  --td-brand-color-light-hover: #001043;
  --td-brand-color-dark: #6e9fff;
  --td-brand-color-disabled: #001f61;
  /* TDesign 基础色（暗色） */
  --td-bg-color-container: #1a2029;
  --td-bg-color-page: #10141a;
  --td-bg-color-container-hover: #202731;
  --td-bg-color-container-active: #27313d;
  --td-bg-color-secondarycontainer: #202731;
  --td-bg-color-secondarycontainer-hover: #27313d;
  --td-bg-color-secondarycontainer-active: #2c3642;
  --td-text-color-primary: #edf1f7;
  --td-text-color-secondary: #b7c0ce;
  --td-text-color-placeholder: #8995a6;
  --td-border-level-1-color: #303946;
  --td-border-level-2-color: #3d4857;
  --td-error-color: #e34d59;
  --td-success-color: #00a870;
  --td-warning-color: #ed7b2f;
  --primary: #7ca1dc;
  --primary-light: #99b8e6;
  /* 表格列高亮统一色（暗色主题：比背景亮一档的蓝灰） */
  --col-hl-bg: #2a3854;
  --col-hl-header-bg: #31446b;
  --row-hl-bg: #242d3c;
  --sidebar-bg: #171c24;
  --sidebar-hover: #222a35;
  --sidebar-active: rgba(124, 161, 220, 0.16);
  --sidebar-text: #b8c1cf;
  --sidebar-text-active: var(--primary);
  --bg: #10141a;
  --card-bg: #1a2029;
  --surface-muted: #202731;
  --surface-hover: #27313d;
  --table-stripe-bg: #1d242d;
  --switch-off-bg: #4e5a69;
  --switch-disabled-bg: #343e4b;
  --text-primary: #edf1f7;
  --text-secondary: #b7c0ce;
  --text-muted: #8995a6;
  --border: #303946;
  --border-strong: #3d4857;
  --focus-ring: #90afe0;
  --scrollbar-track: #171d25;
  --scrollbar-thumb: #4e5a69;
  --scrollbar-thumb-hover: #6d7a8b;
  --shadow-card: 0 1px 3px rgba(0, 0, 0, 0.28), 0 14px 34px rgba(0, 0, 0, 0.18);
}

html,
body,
#app {
  margin: 0;
  min-width: 900px;
  min-height: 100%;
  background: var(--bg);
  color: var(--text-primary);
}

html {
  transition: background-color 0.2s ease, color 0.2s ease;
}

body {
  font-family: "Segoe UI", "Microsoft YaHei UI", "Microsoft YaHei", sans-serif;
  -webkit-font-smoothing: antialiased;
  text-rendering: optimizeLegibility;
}

.app-container {
  height: 100vh;
}

.app-aside {
  background: var(--sidebar-bg);
  overflow: hidden;
  transition: width 0.3s cubic-bezier(0.16, 1, 0.3, 1), background-color 0.2s ease, border-color 0.2s ease;
  position: relative;
  display: flex;
  flex-direction: column;
  border-right: 1px solid var(--border);
  /* 关键：t-layout 是 flex 容器；当路由页面（如 BoxLabel）内容过宽导致
     aside + main 总宽度超过视口时，aside 默认 flex-shrink:1 会被压缩到接近 0，
     视觉上"侧边栏消失"。强制 aside 不被压缩，main 自行处理溢出/滚动。 */
  flex-shrink: 0;
  min-width: 56px;
}

.menu-scrollbar {
  flex: 1;
}

.search-wrapper {
  padding: 12px 10px 8px;
  flex-shrink: 0;
}

.search-wrapper.search-collapsed {
  padding: 12px 6px 6px;
}

.app-menu {
  border-right: none;
  background: transparent;
  padding: 8px 0;
  flex: 1;
  overflow-y: auto;
}

.app-menu .t-menu__item {
  color: var(--sidebar-text);
  height: 40px;
  line-height: 40px;
  margin: 2px 8px;
  border-radius: 6px;
  transition: all 0.2s ease;
  display: flex;
  align-items: center;
  text-align: center;
}

/* 二级菜单项保持与一级菜单图标对齐，缩进适度 */
.app-menu .t-submenu .t-menu__item {
  padding-left: 16px;
}

/* ── 折叠态优化：紧凑、居中、统一节奏 ── */
.app-menu.t-is-collapsed {
  padding: 4px 0;
}

.app-menu.t-is-collapsed .t-menu__item {
  justify-content: center;
  padding: 0;
  margin: 1px 5px;
  height: 36px;
  border-radius: 8px;
}

.app-menu.t-is-collapsed .t-menu__item .t-icon {
  font-size: 20px;
}

.app-menu .t-menu__item:hover {
  background: var(--sidebar-hover);
  color: var(--sidebar-text-active);
}

.app-menu .t-menu__item.t-is-active {
  background: var(--sidebar-active);
  color: var(--primary);
  font-weight: 600;
}

.app-menu .t-menu__item .t-icon {
  font-size: 18px;
}

.menu-group-title {
  display: block;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  font-size: 11px;
  color: var(--text-muted);
  letter-spacing: 1.5px;
  font-weight: 600;
  line-height: 16px;
  padding: 2px 16px 0;
}

/* 折叠态分组标题更紧凑 */
.app-menu.t-is-collapsed .menu-group-title {
  padding: 2px 0 0;
  text-align: center;
}

.t-menu-placeholder {
  display: block;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.app-menu.t-is-collapsed .t-menu-placeholder {
  display: none;
}

.side-foot {
  padding: 6px 14px 2px;
  flex-shrink: 0;
}

.build-badge {
  display: inline-block;
  font-family: 'SFMono-Regular', Consolas, 'Liberation Mono', Menlo, monospace;
  font-size: 11px;
  line-height: 18px;
  color: var(--sidebar-text, #8a94a6);
  background: var(--sidebar-hover, rgba(255, 255, 255, 0.06));
  border: 1px solid var(--border-subtle, rgba(125, 135, 155, 0.25));
  border-radius: 4px;
  padding: 0 6px;
  user-select: text;
  cursor: default;
  letter-spacing: 0.3px;
}

.app-aside.is-collapsed .side-foot {
  display: none;
}

.collapse-btn {
  width: 100%;
  height: 36px;
  display: flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  border-radius: 8px;
  color: var(--sidebar-text);
  background: transparent;
  border: 0;
  border-top: 1px solid var(--border);
  font-size: 14px;
  flex-shrink: 0;
  transition: color 0.2s ease, background-color 0.2s ease, transform 0.2s ease;
}

.collapse-btn:hover {
  color: var(--primary-light);
  background: var(--sidebar-hover);
}

.collapse-btn:active {
  transform: scale(0.98);
}

.collapse-btn:focus-visible,
.t-button:focus-visible,
.t-link:focus-visible {
  outline: 2px solid var(--focus-ring);
  outline-offset: 2px;
}

.app-main {
  background: var(--bg);
  padding: 24px;
  overflow: hidden;
  height: 100vh;
  box-sizing: border-box;
  /* flex 关键：min-width:0 允许 main 在 flex 中正确收缩（不被子元素 min-content 撑开），
     与 .app-aside 的 flex-shrink:0 配合，确保侧边栏不被压缩消失。 */
  min-width: 0;
  flex: 1 1 0;
}

/* 过渡动画 */
.fade-slide-enter-active,
.fade-slide-leave-active {
  transition: opacity 0.25s ease, transform 0.25s ease;
}

.fade-slide-enter-from {
  opacity: 0;
  transform: translateY(8px);
}

.fade-slide-leave-to {
  opacity: 0;
  transform: translateY(-8px);
}

/* 全屏模式 */
.page-container.is-fullscreen { position: fixed; top: 0; left: 0; width: 100vw; height: 100vh; z-index: 2000; background: var(--bg); padding: 0; overflow: auto; }
.page-container.is-fullscreen > .t-card { height: 100%; display: flex; flex-direction: column; margin: 0; border: none; border-radius: 0; box-shadow: none; }
.page-container.is-fullscreen > .t-card > .t-card__header { display: none; }
.page-container.is-fullscreen > .t-card > .t-card__body { flex: 1; overflow: hidden; padding: 12px; }

/* 非全屏模式：祖先链 flex 撑开高度，避免 DataTable 撑爆整页被 overflow:hidden 裁掉。
   关键：TDesign 会用 t-loading__parent 等 wrapper 包裹 t-card__body / t-tabs__content / t-tab-panel，
   原 > 直接子代选择器匹配不到，导致 flex 链断在 t-card__body（仍为 flow-root）、
   record-table-scroll 塌缩到 0。整段改用后代选择器（限定在 .page-container 内）保证全链撑开。 */
.app-main { display: flex; flex-direction: column; }
.page-container { display: flex; flex-direction: column; min-height: 0; flex: 1; }
.page-container .t-card,
.page-container .t-card .t-loading__parent,
.page-container .t-card__body,
.page-container .t-tabs,
.page-container .t-tabs__content,
.page-container .t-tab-panel {
  display: flex;
  flex-direction: column;
  min-height: 0;
  flex: 1;
}
.page-container .t-card__body { padding: 12px; overflow: hidden; }

/* 全屏退出按钮（所有页面共用） */
.fullscreen-exit-btn {
  position: fixed;
  top: 12px;
  right: 12px;
  z-index: 2001;
  box-shadow: 0 2px 12px rgba(0, 0, 0, 0.15);
}

/* 启动后自动从云端同步数据的全局提示条 */
.sync-bar {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  margin-bottom: 14px;
  padding: 8px 14px;
  border-radius: 8px;
  font-size: 13px;
  line-height: 1.4;
  box-shadow: var(--shadow-card);
  border: 1px solid transparent;
  align-self: flex-start;
}
.sync-bar--syncing {
  color: var(--primary);
  background: rgba(49, 94, 168, 0.08);
  border-color: rgba(49, 94, 168, 0.18);
}
.sync-bar--done {
  color: #2e7d32;
  background: rgba(46, 125, 50, 0.08);
  border-color: rgba(46, 125, 50, 0.18);
}
.sync-bar--skipped,
.sync-bar--error {
  color: #b26a00;
  background: rgba(178, 106, 0, 0.08);
  border-color: rgba(178, 106, 0, 0.18);
}
.sync-bar--update {
  color: var(--primary);
  background: rgba(49, 94, 168, 0.08);
  border-color: rgba(49, 94, 168, 0.18);
  gap: 4px;
}
.sync-bar--update .sync-bar-text {
  margin-right: 8px;
}
.sync-bar-spin {
  animation: sync-bar-rotate 0.9s linear infinite;
}
.sync-bar-icon {
  flex-shrink: 0;
}
.sync-bar-text {
  font-weight: 500;
}
@keyframes sync-bar-rotate {
  from { transform: rotate(0deg); }
  to { transform: rotate(360deg); }
}
.sync-bar-fade-enter-active,
.sync-bar-fade-leave-active {
  transition: opacity 0.3s ease, transform 0.3s ease;
}
.sync-bar-fade-enter-from,
.sync-bar-fade-leave-to {
  opacity: 0;
  transform: translateY(-6px);
}

/* 菜单滚动条样式 */
.app-menu::-webkit-scrollbar {
  width: 0;
  height: 0;
}
.app-menu::-webkit-scrollbar-thumb {
  background: transparent;
}
.app-menu::-webkit-scrollbar-track {
  background: transparent;
}

/* 详细错误通知：保留换行并显示后端原因与处理建议 */
.detailed-error-notification {
  width: min(480px, calc(100vw - 32px));
}

.detailed-error-notification .t-notification__content {
  color: var(--text-secondary);
  white-space: pre-line;
  overflow-wrap: anywhere;
  line-height: 1.6;
  text-align: left;
}

/* 页面容器 */
.page-container {
  display: flex;
  flex-direction: column;
  height: 100%;
  overflow: hidden;
}

.card-header {
  display: flex;
  align-items: center;
  gap: 10px;
  font-size: 17px;
  font-weight: 600;
  color: var(--text-primary);
}

.action-buttons {
  display: flex;
  gap: 12px;
  margin-bottom: 16px;
}

.tab-header {
  margin-bottom: 12px;
  display: flex;
  justify-content: flex-end;
  flex-shrink: 0;
}

.record-pane > .tab-header,
.association-pane > .tab-header {
  min-height: 58px;
  margin-bottom: 14px;
  padding: 10px 12px 10px 16px;
  align-items: center;
  justify-content: space-between;
  gap: 20px;
  box-sizing: border-box;
  border: 1px solid var(--border);
  border-radius: 12px;
  background: var(--surface-muted);
  box-shadow: inset 0 1px 0 color-mix(in srgb, var(--card-bg) 85%, transparent);
}

.record-heading {
  min-width: 0;
  display: flex;
  align-items: baseline;
  gap: 10px;
}

.record-heading__title {
  color: var(--text-primary);
  font-size: 16px;
  font-weight: 650;
  line-height: 1.35;
  letter-spacing: 0.01em;
}

.record-heading__count {
  color: var(--text-muted);
  font-size: 12px;
  line-height: 1.5;
  white-space: nowrap;
}

.tab-header > .t-button {
  flex-shrink: 0;
}

/* 记录/关联 tabs：仅中间表格区滚动，工具栏与分页始终留在可视区 */
.record-pane,
.association-pane {
  overflow: hidden;
}

.record-table-scroll {
  flex: 1;
  min-height: 0;
  width: 100%;
  padding: 8px;
  overflow: auto;
  box-sizing: border-box;
  overscroll-behavior: contain;
  scrollbar-gutter: stable;
  scrollbar-width: thin;
  scrollbar-color: var(--scrollbar-thumb) var(--scrollbar-track);
  border: 1px solid var(--border);
  border-radius: 12px;
  background: color-mix(in srgb, var(--surface-muted) 70%, var(--card-bg));
  box-shadow: inset 0 1px 2px rgba(23, 34, 51, 0.04);
}

.record-table-scroll > .record-table {
  min-width: 100%;
  background: var(--card-bg);
}

/* 全局：隐藏 TDesign 表格内全宽的"搜索 X，找到 N 条结果 清空筛选"结果行。
   筛选下拉已提供"重置/确认"按钮（showConfirmAndReset），
   该行在表格横向溢出时要拖滚动条才能看到，故移除。 */
.t-table__first-full-row {
  display: none;
}

.record-table .t-table__body .t-table__td,
.record-table .t-table__body .t-table__td .t-table__td-content {
  height: auto;
  overflow: visible;
  text-overflow: clip;
  white-space: normal;
  overflow-wrap: anywhere;
  word-break: break-word;
  line-height: 1.55;
}

.record-table .t-table__body .t-table__td {
  padding-top: 11px;
  padding-bottom: 11px;
}

.record-table .t-table__th .t-table__th-cell {
  font-weight: 600;
}

.record-pagination-bar {
  min-height: 48px;
  margin-top: 12px;
  padding: 12px 4px 0;
  display: flex;
  align-items: center;
  justify-content: flex-end;
  flex-shrink: 0;
  border-top: 1px solid var(--border);
}

.record-pagination {
  flex-shrink: 0;
  justify-content: flex-end;
}

.record-pagination :is(button, .t-select):focus-visible {
  outline: 2px solid var(--focus-ring);
  outline-offset: 2px;
}

.record-table-scroll::-webkit-scrollbar {
  width: 10px;
  height: 10px;
}

.record-table-scroll::-webkit-scrollbar-track {
  background: var(--scrollbar-track);
  border-radius: 5px;
}

.record-table-scroll::-webkit-scrollbar-thumb {
  background: var(--scrollbar-thumb);
  border: 2px solid var(--scrollbar-track);
  border-radius: 5px;
}

.record-table-scroll::-webkit-scrollbar-thumb:hover {
  background: var(--scrollbar-thumb-hover);
}

/* 搜索跳转高亮动画：仅临时 class .highlight-flash 承担（2 秒后移除，只播一次），
   作用于 td（tr 背景被单元格背景盖住不可见）；.row-highlight 只是目标行标记、不带动画，
   避免表格重渲染（如 wrapHeight 抖动）时动画反复重播导致一直闪。 */
.highlight-flash,
.highlight-flash td {
  animation: flash-highlight 3s ease 1;
}
@keyframes flash-highlight {
  0%, 100% { background: inherit; }
  10%, 30%, 50% { background: var(--sidebar-active) !important; }
  20%, 40% { background: color-mix(in srgb, var(--primary) 22%, var(--card-bg)) !important; }
}

@media (prefers-reduced-motion: reduce) {
  *,
  *::before,
  *::after {
    scroll-behavior: auto !important;
    animation-duration: 0.01ms !important;
    animation-iteration-count: 1 !important;
    transition-duration: 0.01ms !important;
  }
}

/* 弹窗层级抬升至 3200：需盖过业务自绘全屏浮层（附件工作区 z:3000），
   否则函数式确认框（DialogPlugin，如"删除附件"确认）会被压在浮层下
   看不见；仍低于公差键盘（z:5000） */
.t-dialog__ctx.t-dialog__ctx--fixed {
  z-index: 3200;
}

/* ── 弹窗垂直定位与高度约束（全局，弹窗已 attach 到 body）──
   TDesign 默认 placement=top：`padding-top: 20vh + align-items: flex-start`——
   弹窗顶部有大片固定留白；高弹窗（打印设置等）在矮窗口下 20vh+弹窗高+48px 超出
   视口，外层 __wrap（fixed + overflow:auto）出现滚动条，弹窗被推低、按钮出视口。
   修复：
   1) 全部弹窗垂直居中（含 top 预设），留白对称 48px；
   2) 面板限高 calc(100vh - 96px)（恰等于上下留白之和），任何高度都不触发外层滚动；
   3) 超高内容仅 __body 内部滚动，头部/底部按钮常驻可见。 */
/* 选择器必须带 .t-dialog__ctx 前缀：TDesign 原规则
   .t-dialog__ctx .t-dialog__position.t-dialog--top 特异性更高（0,3,0），
   少写前缀会被静默压制——弹窗不居中的真因 */
.t-dialog__ctx .t-dialog__position.t-dialog--top {
  padding-top: 48px;
  align-items: center;
}
.t-dialog__position .t-dialog {
  /* 留白 48×2=96 之外再留 24px 余量：吸收 DPI 缩放下 vh 小数像素取整，
     「恰好等于视口」会被 1~2px 舍入差顶出滚动条 */
  max-height: calc(100vh - 120px);
  display: flex;
  flex-direction: column;
}
.t-dialog__position .t-dialog > .t-dialog__body {
  min-height: 0;
  overflow-y: auto;
}
/* 外层兜底：弹窗面板已限高，外层 wrap 永远不该滚动；
   设为 hidden 防止 DPI 取整差等 1~2px 溢出造成「看不见滚动条却能滚」的幽灵滚动 */
.t-dialog__ctx .t-dialog__wrap {
  overflow: hidden;
}
/* 弹窗内部滚动条可见化：TDesign 默认 thumb 近乎透明，
   「内容可滚但看不到滚动条」易被误解为布局异常 */
.t-dialog__position .t-dialog > .t-dialog__body {
  scrollbar-width: thin;
}
.t-dialog__position .t-dialog > .t-dialog__body::-webkit-scrollbar {
  width: 6px;
}
.t-dialog__position .t-dialog > .t-dialog__body::-webkit-scrollbar-thumb {
  background: rgba(128, 128, 128, 0.4);
  border-radius: 3px;
}
.t-dialog__position .t-dialog > .t-dialog__body::-webkit-scrollbar-thumb:hover {
  background: rgba(128, 128, 128, 0.65);
}
</style>
