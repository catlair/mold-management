// 桌面端前端热更（OTA）：与移动端 APK 壳同一插件（tauri-plugin-hot-update，支持 desktop）。
// 流程：应用挂载即 notifyAppReady 提交健康确认（未确认的 bundle 下次启动回滚拉黑）；
// 启动 8s 后静默 check+download，热更包在下次冷启动生效；完整版安装包更新通道保持不变。
// 配置见 src-tauri/tauri.conf.json plugins.hot-update（manifest 指向 mold-updates/pc-hot-update/）。
import { isTauriEnvironment } from '../api'

export interface HotUpdateOutcome {
  status: 'staged' | 'upToDate' | 'blacklisted' | 'shellTooOld' | 'alreadyStaged' | 'available'
  version?: string
  offered?: string
  required?: string
}

export async function checkAndApplyHotUpdate(): Promise<HotUpdateOutcome> {
  const { download } = await import('tauri-plugin-hot-update-api')
  return (await download()) as unknown as HotUpdateOutcome
}

/** 当前前端来源与版本（embedded = 壳内置；ota = 热更包）。 */
export async function currentBundleInfo(): Promise<{ source: string; version: string } | null> {
  if (!isTauriEnvironment()) return null
  try {
    const { currentBundle } = await import('tauri-plugin-hot-update-api')
    const bundle = await currentBundle()
    return { source: bundle.source, version: bundle.version }
  } catch {
    return null
  }
}

/** 应用挂载后调用：提交本次启动的 bundle 健康确认（幂等；非 OTA 启动为 no-op）。 */
export async function notifyAppReady(): Promise<void> {
  if (!isTauriEnvironment()) return
  try {
    const { notifyAppReady } = await import('tauri-plugin-hot-update-api')
    await notifyAppReady()
  } catch {
    /* 确认失败不影响使用：最坏情况本次 bundle 被回滚重试 */
  }
}
