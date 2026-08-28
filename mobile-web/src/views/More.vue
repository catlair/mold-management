<script setup lang="ts">
import { computed, ref } from 'vue'
import { useRouter } from 'vue-router'
import { MessagePlugin } from 'tdesign-vue-next'
import { UserIcon, SunnyIcon, MoonIcon, RefreshIcon, DocumentUpdateIcon, InfoCircleIcon, LogoutIcon, LoadingIcon } from 'tdesign-icons-vue-next'
import { useTheme } from '../composables/useTheme'
import { useFontScale } from '../composables/useFontScale'
import { useAuthSession } from '../composables/useAuthSession'
import { webSyncFromSupabase } from '../api/sync'

const router = useRouter()
const { themeMode, setTheme } = useTheme()
const { fontScale, setFontScale } = useFontScale()
const { email, loggedIn, logout } = useAuthSession()

const syncing = ref(false)
const loggingOut = ref(false)
const accountName = computed(() => {
  if (!loggedIn.value || !email.value) return '未登录'
  return email.value.replace('@mold.local', '')
})

const themeOptions = [
  { value: 'light', label: '浅色', icon: SunnyIcon },
  { value: 'dark', label: '深色', icon: MoonIcon },
  { value: 'system', label: '跟随系统', icon: RefreshIcon },
]

const fontOptions = [
  { value: 'small', label: '小' },
  { value: 'normal', label: '标准' },
  { value: 'large', label: '大' },
]

async function onSync() {
  if (syncing.value) return
  syncing.value = true
  MessagePlugin.loading('正在从云端同步…')
  try {
    await webSyncFromSupabase({ force: true })
    MessagePlugin.success('同步完成')
  } catch (e) {
    MessagePlugin.error(e instanceof Error ? e.message : '同步失败')
  } finally {
    syncing.value = false
  }
}

function onUpdateCheck() {
  MessagePlugin.info('当前已是最新版本')
}

function onAbout() {
  MessagePlugin.info('模具管理 移动端 v0.1.0')
}

async function onLogout() {
  if (loggingOut.value) return
  loggingOut.value = true
  try {
    await logout()
    MessagePlugin.success('已退出登录')
    router.replace('/login')
  } finally {
    loggingOut.value = false
  }
}
</script>

<template>
  <div class="m-page more">
    <section class="more__profile">
      <div class="more__avatar"><UserIcon /></div>
      <div class="more__info">
        <p class="more__name">{{ accountName }}</p>
        <p class="more__email">{{ email ?? '本地模式' }}</p>
      </div>
      <span class="more__status" :class="loggedIn ? 'is-online' : ''">
        {{ loggedIn ? '已登录' : '离线' }}
      </span>
    </section>

    <section class="more__card">
      <h3 class="more__card-title">外观</h3>
      <div class="more__row">
        <span class="more__row-label">主题模式</span>
        <div class="seg">
          <button
            v-for="o in themeOptions"
            :key="o.value"
            class="seg__item"
            :class="{ 'is-active': themeMode === o.value }"
            @click="setTheme(o.value as any)"
          >
            {{ o.label }}
          </button>
        </div>
      </div>
      <div class="more__row">
        <span class="more__row-label">字号档位</span>
        <div class="seg">
          <button
            v-for="o in fontOptions"
            :key="o.value"
            class="seg__item"
            :class="{ 'is-active': fontScale === o.value }"
            @click="setFontScale(o.value as any)"
          >
            {{ o.label }}
          </button>
        </div>
      </div>
    </section>

    <section class="more__card">
      <h3 class="more__card-title">数据</h3>
      <button class="more__item" :disabled="syncing" @click="onSync">
        <LoadingIcon v-if="syncing" class="more__item-icon spin" />
        <RefreshIcon v-else class="more__item-icon" />
        <span class="more__item-label">从云端同步数据</span>
        <span class="more__item-hint">{{ syncing ? '同步中…' : '手动拉取云端最新数据' }}</span>
      </button>
    </section>

    <section class="more__card">
      <h3 class="more__card-title">关于</h3>
      <button class="more__item" @click="onUpdateCheck">
        <DocumentUpdateIcon class="more__item-icon" />
        <span class="more__item-label">检查更新</span>
        <span class="more__item-hint">v0.1.0</span>
      </button>
      <button class="more__item" @click="onAbout">
        <InfoCircleIcon class="more__item-icon" />
        <span class="more__item-label">关于</span>
        <span class="more__item-hint">模具管理移动端</span>
      </button>
    </section>

    <section class="more__card">
      <button class="more__item more__item--danger" @click="onLogout">
        <LogoutIcon class="more__item-icon" />
        <span class="more__item-label">退出登录</span>
      </button>
    </section>

    <p class="more__version">模具管理 · 移动端 v0.1.0</p>
  </div>
</template>

<style scoped>
.more {
  padding: 1rem;
  padding-bottom: calc(5rem + var(--safe-bottom));
  display: flex;
  flex-direction: column;
  gap: 0.9rem;
}

.more__profile {
  display: flex;
  align-items: center;
  gap: 0.85rem;
  padding: 1.15rem 1.1rem;
  border-radius: 16px;
  background: linear-gradient(135deg, var(--brand) 0%, var(--brand-light) 100%);
  color: #fff;
  box-shadow: 0 6px 18px rgba(61, 111, 224, 0.25);
}

.more__avatar {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 3.1rem;
  height: 3.1rem;
  border-radius: 50%;
  font-size: 1.6rem;
  background: rgba(255, 255, 255, 0.25);
  flex-shrink: 0;
}

.more__info {
  flex: 1;
  min-width: 0;
}

.more__name {
  font-size: 1.2rem;
  font-weight: 700;
}

.more__email {
  margin-top: 0.15rem;
  font-size: 0.85rem;
  opacity: 0.85;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.more__status {
  padding: 0.25rem 0.65rem;
  border-radius: 999px;
  font-size: 0.78rem;
  background: rgba(255, 255, 255, 0.2);
}

.more__status.is-online {
  background: rgba(255, 255, 255, 0.32);
}

.more__card {
  border: 1px solid var(--border);
  border-radius: 16px;
  background: var(--card);
  padding: 0.9rem 1.05rem;
}

.more__card-title {
  font-size: 0.85rem;
  font-weight: 600;
  color: var(--text-muted);
  margin-bottom: 0.4rem;
  letter-spacing: 0.04em;
}

.more__row {
  display: flex;
  flex-direction: column;
  align-items: stretch;
  gap: 0.6rem;
  padding: 0.7rem 0;
}

.more__row-label {
  font-size: 1rem;
  font-weight: 500;
  color: var(--text-secondary);
}

.seg {
  display: flex;
  gap: 0.35rem;
  padding: 0.3rem;
  border-radius: 12px;
  background: var(--bg);
}

.seg__item {
  flex: 1;
  min-width: 0;
  padding: 0.55rem 0.6rem;
  border: none;
  border-radius: 9px;
  font-size: 0.95rem;
  font-weight: 500;
  color: var(--text-secondary);
  background: transparent;
  cursor: pointer;
  transition:
    background 0.15s,
    color 0.15s;
}

.seg__item.is-active {
  background: var(--brand);
  color: #fff;
  font-weight: 600;
}

.more__item {
  display: flex;
  align-items: center;
  gap: 0.75rem;
  width: 100%;
  padding: 0.9rem 0;
  border: none;
  background: transparent;
  text-align: left;
  cursor: pointer;
}

.more__item:disabled {
  opacity: 0.6;
  cursor: default;
}

.more__item + .more__item {
  border-top: 1px solid var(--border);
}

.more__item-icon {
  font-size: 1.35rem;
  color: var(--brand);
  flex-shrink: 0;
}

.more__item-label {
  flex: 1;
  font-size: 1.05rem;
  font-weight: 500;
  color: var(--text-primary);
}

.more__item-hint {
  font-size: 0.85rem;
  color: var(--text-muted);
}

.more__item--danger .more__item-icon {
  color: var(--danger);
}

.more__item--danger .more__item-label {
  color: var(--danger);
}

.more__version {
  margin-top: 0.4rem;
  text-align: center;
  font-size: 0.8rem;
  color: var(--text-muted);
}
</style>
