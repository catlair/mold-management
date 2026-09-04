<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { MessagePlugin, DialogPlugin } from 'tdesign-vue-next'
import { UserIcon, SunnyIcon, MoonIcon, RefreshIcon, DocumentUpdateIcon, InfoCircleIcon, LogoutIcon, LoadingIcon, RollbackIcon, ClearIcon } from 'tdesign-icons-vue-next'
import { useTheme } from '../composables/useTheme'
import { useFontScale } from '../composables/useFontScale'
import { useAuthSession } from '../composables/useAuthSession'
import { isTauri } from '../utils/isTauri'
import { checkAndApplyHotUpdate } from '../utils/hotUpdate'
import { fetchRemoteUpdate, isNewerVersion, downloadUpdate } from '../utils/appUpdate'
import { reportSyncError } from '../utils/syncError'
import { webSyncFromSupabase } from '../api/sync'
import { listSyncBackups, restoreSyncBackup } from '../api/cache'

const router = useRouter()
const { themeMode, setTheme } = useTheme()
const { fontScale, setFontScale } = useFontScale()
const { email, loggedIn, logout } = useAuthSession()
// 是否运行在 Tauri 壳内：Service Worker 相关功能仅存在于 Web PWA
const inTauri = isTauri()
// 构建期注入的版本号（declare const 全局常量在模板作用域不可达，桥接为局部变量）
const appVersion = __APP_VERSION__
// 壳内运行包版本（热更来源），用于「检查更新」结果展示与版本卡。
const runningVersion = ref('')
const runningSource = ref('')
onMounted(async () => {
  if (!isTauri) return
  try {
    const { currentBundle } = await import('tauri-plugin-hot-update-api')
    const b = await currentBundle()
    runningVersion.value = b.version
    runningSource.value = b.source === 'ota' ? '热更' : '内置'
  } catch {
    /* 非壳或插件不可用 */
  }
})

const syncing = ref(false)
const restoring = ref(false)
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
  if (!loggedIn.value) {
    MessagePlugin.warning('未登录，已取消同步以保护本地数据，请先登录')
    return
  }
  if (typeof navigator !== 'undefined' && navigator.onLine === false) {
    MessagePlugin.warning('当前离线：改动已存本地，联网后会自动同步到云端')
    return
  }
  syncing.value = true
  MessagePlugin.loading('正在从云端同步…')
  try {
    await webSyncFromSupabase({ force: true })
    MessagePlugin.success('同步完成')
  } catch (e) {
    reportSyncError(e)
  } finally {
    syncing.value = false
  }
}

async function onRestore() {
  if (restoring.value) return
  let backups: Awaited<ReturnType<typeof listSyncBackups>>
  try {
    backups = await listSyncBackups()
  } catch {
    backups = []
  }
  if (backups.length === 0) {
    MessagePlugin.warning('暂无同步前快照，无法回滚')
    return
  }
  const latest = backups[0]
  const dialog = DialogPlugin.confirm({
    header: '回滚本地数据',
    body: `将把本地数据回滚到 ${new Date(latest.createdAt).toLocaleString()} 的快照（${latest.tableCount} 张表 / ${latest.rowCount} 条记录）。回滚会整表替换当前本地数据，确定继续吗？`,
    confirmBtn: { content: '回滚', theme: 'danger' },
    cancelBtn: '取消',
    onConfirm: async () => {
      restoring.value = true
      try {
        const r = await restoreSyncBackup()
        if (r) {
          MessagePlugin.success(`已回滚 ${r.tableCount} 张表 / ${r.rowCount} 条数据`)
          window.dispatchEvent(new CustomEvent('mold:data-synced', { detail: {} }))
        } else {
          MessagePlugin.error('回滚失败，未找到有效快照')
        }
      } finally {
        restoring.value = false
        dialog.destroy()
      }
    },
  })
}

async function onForceReload() {
  const dialog = DialogPlugin.confirm({
    header: '强制刷新',
    body: '将清除页面缓存（Service Worker 与 Cache Storage）并重新加载页面，业务数据不受影响。页面更新后仍显示旧内容、或缓存异常无法清空时使用。',
    confirmBtn: { content: '刷新', theme: 'primary' },
    cancelBtn: '取消',
    onConfirm: async () => {
      dialog.destroy()
      try {
        // 1. 清空全部 Cache Storage（PWA 预缓存与运行时缓存的唯一来源）
        if (typeof caches !== 'undefined') {
          const keys = await caches.keys()
          await Promise.all(keys.map((k) => caches.delete(k)))
        }
        // 2. 注销全部 Service Worker：重载后由页面重新注册并预缓存最新构建产物，
        //    避免旧 SW 对过期资源仍按旧缓存策略返回
        if (typeof navigator !== 'undefined' && 'serviceWorker' in navigator) {
          const regs = await navigator.serviceWorker.getRegistrations()
          await Promise.all(regs.map((r) => r.unregister()))
        }
      } catch (e) {
        console.warn('[more] 清理页面缓存失败，仍执行刷新', e)
      }
      // 3. 整页重载：此时已无 SW 与缓存，直接回源拉取最新页面
      window.location.reload()
    },
    onClose: () => dialog.destroy(),
  })
}

async function onUpdateCheck() {
  if (!inTauri) {
    // Web PWA 由 Service Worker autoUpdate 自动更新，无需人工检查
    MessagePlugin.info('当前已是最新版本')
    return
  }
  // 壳内：检查更新 = ① 前端 OTA 热更包（插件校验签名/哈希，staged 后下次冷启动生效）
  //        ② 完整版 APK（manifest 取自 mold-updates/tauri-mobile.json，无更新则在 App 内给下载链接）
  const checking = await MessagePlugin.loading('正在检查更新…')
  let outcome: Awaited<ReturnType<typeof checkAndApplyHotUpdate>>
  try {
    outcome = await checkAndApplyHotUpdate()
  } catch (e) {
    checking.close()
    MessagePlugin.error(`检查更新失败：${e instanceof Error ? e.message : String(e)}`)
    return
  }
  checking.close()
  if (outcome.status === 'staged') {
    MessagePlugin.success(`新版本${outcome.version ? ` v${outcome.version}` : ''}已下载，完全退出 App 后重新打开生效`)
    return
  }
  // 完整版（APK）通道：热更无新包/已暂存后，若发布了更高的完整版则弹下载链接
  const current = runningVersion.value || appVersion
  let remote: Awaited<ReturnType<typeof fetchRemoteUpdate>> = null
  let manifestError = ''
  try {
    remote = await fetchRemoteUpdate()
  } catch (e) {
    // 清单拉取失败（弱网等）：不阻塞下面的 OTA 结果提示，但记录原因
    manifestError = e instanceof Error ? e.message : String(e)
  }
  if (remote && current && isNewerVersion(remote.version, current)) {
    const dialog = DialogPlugin.confirm({
      header: '发现完整版更新',
      body: `检测到新安装包 v${remote.version}（当前 v${current}）。${remote.notes ? `更新说明：${remote.notes}。` : ''}安装包链接：${remote.apkUrl}`,
      confirmBtn: { content: `下载 v${remote.version}`, theme: 'primary' },
      cancelBtn: '暂不',
      onConfirm: async () => {
        try {
          await downloadUpdate(remote)
          MessagePlugin.success('已打开下载页，请到浏览器/通知栏查看下载进度')
        } catch {
          MessagePlugin.warning('打开浏览器失败，请复制链接下载')
        }
        dialog.destroy()
      },
      onClose: () => dialog.destroy(),
    })
    return
  }
  // 两端（OTA + 完整版）都无更新
  if (outcome.status === 'upToDate' || outcome.status === 'alreadyStaged') {
    if (remote?.apkUrl) {
      // 已是最新也给出完整版 APK 直链，方便随时重装/换机
      const dialog = DialogPlugin.confirm({
        header: `已是最新版本 v${current}`,
        body: `完整版安装包直链：\n${remote.apkUrl}`,
        confirmBtn: { content: '打开下载', theme: 'primary' },
        cancelBtn: '关闭',
        onConfirm: async () => {
          try {
            await downloadUpdate(remote)
            MessagePlugin.success('已打开下载页，请到浏览器/通知栏查看下载进度')
          } catch {
            MessagePlugin.warning('打开浏览器失败，请长按复制链接到浏览器下载')
          }
          dialog.destroy()
        },
        onClose: () => dialog.destroy(),
      })
    } else if (manifestError) {
      MessagePlugin.warning(`已是最新（运行 v${current}）；更新清单拉取失败：${manifestError}`)
    } else {
      MessagePlugin.info(`已是最新（运行 v${current}）`)
    }
  } else {
    MessagePlugin.warning(`暂无可用更新（${outcome.status}）`)
  }
}

function onAbout() {
  const run = runningVersion.value ? `（运行 v${runningVersion.value} ${runningSource.value}）` : ''
  MessagePlugin.info(`模具管理 移动端 v${appVersion}${run}`)
}

function onProfileClick() {
  // 未登录时账号卡即登录入口；已登录无动作。
  if (!loggedIn.value) router.push('/login')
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
    <section
      class="more__profile"
      :class="{ 'is-tappable': !loggedIn }"
      @click="onProfileClick"
    >
      <div class="more__avatar"><UserIcon /></div>
      <div class="more__info">
        <p class="more__name">{{ accountName }}</p>
        <p class="more__email">{{ loggedIn ? email : '登录后可同步云端数据' }}</p>
      </div>
      <span v-if="!loggedIn" class="more__login-hint">去登录</span>
      <span v-else class="more__status is-online">已登录</span>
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
        <span class="more__item-hint">{{ syncing ? '同步中…' : '登录后可同步' }}</span>
      </button>
      <button class="more__item" :disabled="restoring" @click="onRestore">
        <LoadingIcon v-if="restoring" class="more__item-icon spin" />
        <RollbackIcon v-else class="more__item-icon" />
        <span class="more__item-label">回滚上次同步前数据</span>
        <span class="more__item-hint">{{ restoring ? '回滚中…' : '误同步可恢复' }}</span>
      </button>
    </section>

    <section class="more__card">
      <h3 class="more__card-title">关于</h3>
      <button class="more__item" @click="onUpdateCheck">
        <DocumentUpdateIcon class="more__item-icon" />
        <span class="more__item-label">检查更新</span>
        <span class="more__item-hint">{{ runningVersion ? '运行 v' + runningVersion + (runningSource ? '（' + runningSource + '）' : '') : 'v' + appVersion }}</span>
      </button>
      <!-- 强制刷新清理的是 Service Worker 与 Cache Storage，仅 Web PWA 存在该机制，壳内隐藏 -->
      <button v-if="!inTauri" class="more__item" @click="onForceReload">
        <ClearIcon class="more__item-icon" />
        <span class="more__item-label">强制刷新</span>
        <span class="more__item-hint">清除页面缓存并重载</span>
      </button>
      <button class="more__item" @click="onAbout">
        <InfoCircleIcon class="more__item-icon" />
        <span class="more__item-label">关于</span>
        <span class="more__item-hint">模具管理移动端</span>
      </button>
    </section>

    <section v-if="loggedIn" class="more__card">
      <button class="more__item more__item--danger" @click="onLogout">
        <LogoutIcon class="more__item-icon" />
        <span class="more__item-label">退出登录</span>
      </button>
    </section>

    <p class="more__version">模具管理 · 移动端 v{{ appVersion }}</p>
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

.more__profile.is-tappable {
  cursor: pointer;
}

.more__profile.is-tappable:active {
  transform: scale(0.99);
}

.more__login-hint {
  flex-shrink: 0;
  padding: 0.35rem 0.8rem;
  border-radius: 999px;
  font-size: 0.85rem;
  font-weight: 600;
  background: #fff;
  color: var(--brand);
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
