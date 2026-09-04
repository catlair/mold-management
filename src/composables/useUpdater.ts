// 桌面端自动更新交互：启动静默检测 + 首次大弹窗（详细说明）+ 之后小提示条（同版本不打扰）
// + 设置页/我的页手动检查入口。「立即更新」后转为**后台下载**：顶部提示条实时显示进度，
// 不阻塞任何操作；下载完成后由 updater 自动运行安装包并重启。非 Tauri 环境全部静默返回。
import { ref, h, computed } from 'vue'
import { DialogPlugin, MessagePlugin } from 'tdesign-vue-next'
import {
  checkForUpdates,
  downloadAndInstallUpdate,
  dismissUpdateVersion,
  isUpdateDismissed,
  type UpdateInfo,
} from '../utils/updater'
import { isTauriEnvironment } from '../api'

// 小提示条状态（App.vue 顶部渲染）：visible 时显示「发现新版本 vX · 立即更新」。
export const updateBanner = ref<{
  visible: boolean
  version: string
}>({ visible: false, version: '' })

// 下载状态（App.vue 提示条实时渲染）：active 时展示进度条/百分比，直到安装重启。
// percent=-1 表示总大小未知（仅展示已下载 MB）。
export const updateDownloadState = ref({
  active: false,
  version: '',
  percent: 0,
  downloaded: 0,
  total: 0,
  finished: false,
  error: '',
})

let bannerTimer: ReturnType<typeof setTimeout> | null = null

function showBanner(version: string) {
  updateBanner.value = { visible: true, version }
  // 小提示条 10 秒后自动收起，避免一直占位（下载进行中由 active 分支接管展示）。
  if (bannerTimer) clearTimeout(bannerTimer)
  bannerTimer = setTimeout(() => {
    updateBanner.value.visible = false
  }, 10000)
}

export function hideUpdateBanner() {
  updateBanner.value.visible = false
  if (bannerTimer) {
    clearTimeout(bannerTimer)
    bannerTimer = null
  }
}

// 立即更新：后台下载 + 顶部提示条进度（幂等：进行中重复调用只提示）。
// 下载/安装期间可正常使用软件；完成后 updater 自动重启。
export function applyUpdate(info: UpdateInfo) {
  if (!isTauriEnvironment()) return
  if (updateDownloadState.value.active) {
    MessagePlugin.info(`v${info.version} 正在后台下载，完成后将自动重启安装`)
    return
  }
  updateDownloadState.value = {
    active: true,
    version: info.version,
    percent: 0,
    downloaded: 0,
    total: 0,
    finished: false,
    error: '',
  }
  MessagePlugin.success('已开始后台下载，可继续使用软件；完成后自动重启安装')

  downloadAndInstallUpdate((p) => {
    const s = updateDownloadState.value
    if (p.total && p.total > 0) s.total = p.total
    if (p.downloaded > s.downloaded) s.downloaded = p.downloaded
    if (p.percent >= 0) s.percent = Math.min(100, p.percent)
  })
    .then(() => {
      const s = updateDownloadState.value
      s.percent = 100
      s.finished = true
      // Windows NSIS：插件随即自动运行安装包并重启应用，提示条随重启消失
    })
    .catch((e) => {
      const s = updateDownloadState.value
      s.active = false
      s.error = e instanceof Error ? e.message : String(e || '未知错误')
      MessagePlugin.error(`更新下载失败：${s.error}`)
      console.warn('[updater] 下载安装失败:', e)
    })
}

// 大弹窗：显示版本 + 更新说明 + 立即更新/稍后。稍后记录本地，同版本不再打扰。
export function promptUpdateDialog(info: UpdateInfo) {
  const dialog = DialogPlugin({
    header: `发现新版本 v${info.version}`,
    body: () =>
      h('div', { style: 'min-width: 320px; max-height: 40vh; overflow-y: auto;' }, [
        h('div', { style: 'color: var(--text-muted); font-size: 12px; margin-bottom: 8px;' }, `当前版本：v${info.currentVersion}`),
        info.body
          ? h('div', {
              style: 'color: var(--text-secondary); font-size: 13px; line-height: 1.7; white-space: pre-wrap;',
            }, info.body)
          : h('div', { style: 'color: var(--text-secondary); font-size: 13px;' }, '已发布新版本，建议尽快更新。'),
        h('div', { style: 'color: var(--text-muted); font-size: 12px; margin-top: 10px;' },
          '点击「立即更新」后将在后台下载（顶部提示条显示进度），期间可继续使用软件，完成后自动重启安装。'),
      ]),
    confirmBtn: '立即更新',
    cancelBtn: '稍后',
    theme: 'info',
    width: 440,
    onConfirm: () => {
      dialog.destroy()
      applyUpdate(info)
    },
    onClose: () => {
      dialog.destroy()
      // 稍后/关闭：记录忽略版本，后续启动只显示小提示条。
      dismissUpdateVersion(info.version)
      showBanner(info.version)
    },
  })
}

// 检查更新并触发交互：
// - silent=true（启动自动）：有新版且未 dismissed → 大弹窗；已 dismissed → 小提示条；无更新静默。
// - silent=false（手动检查）：有新版总是大弹窗；无更新返回 false 供调用方提示「已是最新」。
// 返回是否有可用更新（手动检查场景用于展示提示）。
export async function checkAndPrompt(silent = true): Promise<boolean> {
  if (!isTauriEnvironment()) return false
  const info = await checkForUpdates()
  if (!info) return false
  if (updateDownloadState.value.active) {
    // 下载进行中：不重复弹窗，仅提示
    MessagePlugin.info(`v${info.version} 正在后台下载，完成后将自动重启安装`)
    return true
  }
  if (silent && isUpdateDismissed(info.version)) {
    showBanner(info.version)
    return true
  }
  promptUpdateDialog(info)
  return true
}

export const isUpdaterSupported = computed(() => isTauriEnvironment())
