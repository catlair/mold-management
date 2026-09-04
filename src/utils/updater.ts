// Tauri 自动更新封装：隔离 @tauri-apps/plugin-updater 的调用，供 App.vue 启动检测与手动检查共用。
// 浏览器预览（非 Tauri）环境下 check 直接返回 null，不抛错、不影响页面。
import { check as tauriCheck } from '@tauri-apps/plugin-updater'
import { isTauriEnvironment, offlineModeApi } from '../api'

export interface UpdateInfo {
  version: string
  currentVersion: string
  body?: string
  date?: string
}

export type DownloadProgress = {
  downloaded: number
  total?: number
  percent: number
}

// 本地存储键：记录用户已忽略/稍后再提醒的更新版本，避免每次启动都弹大弹窗。
const DISMISSED_VERSION_KEY = 'updater_dismissed_version'

// 检查是否有可用更新。无更新 / 非 Tauri 环境 / 网络异常均返回 null（静默）。
export async function checkForUpdates(timeoutMs = 10000): Promise<UpdateInfo | null> {
  if (!isTauriEnvironment()) return null
  // 离线模式：完全不联网，跳过更新检查
  try {
    if (await offlineModeApi.get()) return null
  } catch {
    // 读取失败按在线处理
  }
  try {
    const update = await tauriCheck({ timeout: timeoutMs })
    if (!update) return null
    return {
      version: update.version,
      currentVersion: update.currentVersion,
      body: update.body,
      date: update.date,
    }
  } catch (e) {
    console.warn('[updater] 检查更新失败:', e)
    return null
  }
}

// 下载并安装更新。onProgress 回调下载进度：
// percent 0~100（按 Started.contentLength 累计 chunkLength 计算）；total 未知时 percent=-1（仅报已下载字节）。
// 安装完成后由 updater 自动重启应用（Windows NSIS passive 安装）。
export async function downloadAndInstallUpdate(
  onProgress?: (p: DownloadProgress) => void,
): Promise<void> {
  if (!isTauriEnvironment()) return
  const update = await tauriCheck({ timeout: 10000 })
  if (!update) return
  let total: number | undefined
  let downloaded = 0
  await update.downloadAndInstall((event) => {
    if (event.event === 'Started') {
      total = event.data.contentLength
      downloaded = 0
      onProgress?.({ downloaded: 0, total, percent: 0 })
    } else if (event.event === 'Progress') {
      // Progress 事件只带本次 chunkLength，必须自行累计才能算出百分比
      downloaded += event.data.chunkLength
      const percent =
        total && total > 0 ? Math.min(100, (downloaded / total) * 100) : -1
      onProgress?.({ downloaded, total, percent })
    } else if (event.event === 'Finished') {
      onProgress?.({ downloaded, total, percent: 100 })
    }
  })
}

// 记录已忽略的版本（点击「稍后」时调用，同版本不再弹大弹窗）。
export function dismissUpdateVersion(version: string) {
  try {
    localStorage.setItem(DISMISSED_VERSION_KEY, version)
  } catch {
    // 忽略 localStorage 异常
  }
}

// 该版本是否已被用户忽略过。
export function isUpdateDismissed(version: string): boolean {
  try {
    return localStorage.getItem(DISMISSED_VERSION_KEY) === version
  } catch {
    return false
  }
}
