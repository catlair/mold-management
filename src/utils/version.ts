// 版本号获取工具：桌面端（Tauri）取真实应用版本，浏览器预览返回静态 fallback。
import { isTauriEnvironment } from '../api'

// 浏览器预览时的静态版本号（与 src-tauri/tauri.conf.json version 保持一致）。
export const FALLBACK_VERSION = '0.2.1'

export async function getCurrentVersion(): Promise<string> {
  if (!isTauriEnvironment()) return FALLBACK_VERSION
  try {
    const { getVersion } = await import('@tauri-apps/api/app')
    return await getVersion()
  } catch (e) {
    console.warn('[version] 获取版本号失败，回退静态版本', e)
    return FALLBACK_VERSION
  }
}
