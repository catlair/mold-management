// 桌面端自动更新交互：启动静默检测 + 首次大弹窗（详细说明）+ 之后小提示条（同版本不打扰）
// + 设置页手动检查入口（手动检查总是弹大弹窗）。非 Tauri 环境全部静默返回。
import { ref, h, computed } from 'vue'
import { DialogPlugin } from 'tdesign-vue-next'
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

let bannerTimer: ReturnType<typeof setTimeout> | null = null

function showBanner(version: string) {
  updateBanner.value = { visible: true, version }
  // 小提示条 10 秒后自动收起，避免一直占位。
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

// 立即更新并展示下载进度。更新完成后由 updater 自动重启应用。
export function applyUpdate(info: UpdateInfo) {
  const progress = ref(0)
  const status = ref('正在下载更新…')
  const dialog = DialogPlugin({
    header: `正在更新到 v${info.version}`,
    body: () =>
      h('div', { style: 'min-width: 320px;' }, [
        h('div', { style: 'color: var(--text-secondary); font-size: 13px; margin-bottom: 10px;' }, status.value),
        h('div', { style: 'height: 8px; background: var(--surface-muted); border-radius: 4px; overflow: hidden;' }, [
          h('div', {
            style: `height: 100%; width: ${progress.value}%; background: var(--primary); border-radius: 4px; transition: width .2s ease;`,
          }),
        ]),
        h('div', {
          style: 'margin-top: 8px; color: var(--text-muted); font-size: 12px; text-align: right;',
        }, `${progress.value.toFixed(0)}%`),
      ]),
    confirmBtn: null,
    cancelBtn: null,
    closeBtn: false,
    closeOnOverlayClick: false,
    closeOnEscKeydown: false,
  })

  downloadAndInstallUpdate((p) => {
    progress.value = p.percent
  })
    .catch((e) => {
      status.value = `更新失败：${String(e || '未知错误')}`
      console.warn('[updater] 下载安装失败:', e)
    })
    .finally(() => {
      // 安装完成后 updater 会重启应用；此处兜底销毁弹窗（如安装失败时）。
      setTimeout(() => dialog.destroy(), 1500)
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
  if (silent && isUpdateDismissed(info.version)) {
    showBanner(info.version)
    return true
  }
  promptUpdateDialog(info)
  return true
}

export const isUpdaterSupported = computed(() => isTauriEnvironment())
