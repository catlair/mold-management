// 桌面端前端热更（OTA）：与移动端 APK 壳同一插件（tauri-plugin-hot-update，支持 desktop）。
// 流程：应用挂载即 notifyAppReady 提交健康确认（未确认的 bundle 下次启动回滚拉黑）；
// 启动 8s 后静默 check+download，热更包在下次冷启动生效；完整版安装包更新通道保持不变。
// 配置见 src-tauri/tauri.conf.json plugins.hot-update（manifest 指向 mold-updates/pc-hot-update/）。
import { isTauriEnvironment } from '../api'

export interface HotUpdateOutcome {
  status: 'staged' | 'upToDate' | 'blacklisted' | 'shellTooOld' | 'alreadyStaged' | 'available'
  version?: string
  seq?: number
  /** upToDate：清单版本与已见水位线（水位线只增不减，含壳内置版本）。 */
  offered?: string
  watermark?: string
  /** shellTooOld：热更包要求的最低壳版本与当前壳版本。 */
  required?: string
  shell?: string
}

/** 热更结果的可读描述：调用方（手动检查 / 启动静默检查）共用，避免各自吞错。 */
export function describeHotUpdate(outcome: HotUpdateOutcome): string {
  switch (outcome.status) {
    case 'staged':
      return `前端热更 v${outcome.version ?? '?'} 已下载，重启应用后生效`
    case 'alreadyStaged':
      return `前端热更 v${outcome.version ?? '?'} 已下载，重启应用后生效`
    case 'upToDate':
      return `前端热更无新包（清单 v${outcome.offered ?? '?'} ≤ 已见水位线 v${outcome.watermark ?? '?'}）`
    case 'shellTooOld':
      return `前端热更包要求程序 v${outcome.required ?? '?'} 以上（当前 v${outcome.shell ?? '?'}）`
    case 'blacklisted':
      return `前端热更 v${outcome.version ?? '?'} 曾被回滚拉黑，已跳过`
    case 'available':
      return `前端热更 v${outcome.version ?? '?'} 可用（仅检查，未下载）`
    default:
      return `前端热更返回未知状态：${JSON.stringify(outcome)}`
  }
}

/** 错误信息的可读化（invoke 抛出的可能是字符串、Error 或对象）。 */
export function hotUpdateErrorMessage(error: unknown): string {
  if (error instanceof Error) return error.message
  if (typeof error === 'string') return error
  try {
    return JSON.stringify(error)
  } catch {
    return String(error)
  }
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
