// 版本号获取工具：桌面端（Tauri）取真实应用版本，浏览器预览返回静态 fallback。
// 与移动端一致，追加构建 git 短哈希（vite define 注入 __GIT_HASH__），
// 便于确认当前运行实例是否为最新构建（避免「测的是旧版」之争）。
import { isTauriEnvironment } from '../api'

// vite.config.ts 通过 define 注入的 git 短哈希（如 a1b2c3d）。
declare const __GIT_HASH__: string

// 浏览器预览时的静态版本号（与 src-tauri/tauri.conf.json version 保持一致）。
export const FALLBACK_VERSION = '0.2.1'

function withBuildHash(v: string): string {
  const h = typeof __GIT_HASH__ === 'string' ? __GIT_HASH__ : ''
  if (!h || h === 'unknown' || v.includes(`-${h}`)) return v
  return `${v}-${h}`
}

export async function getCurrentVersion(): Promise<string> {
  if (!isTauriEnvironment()) return withBuildHash(FALLBACK_VERSION)
  try {
    const { getVersion } = await import('@tauri-apps/api/app')
    return withBuildHash(await getVersion())
  } catch (e) {
    console.warn('[version] 获取版本号失败，回退静态版本', e)
    return withBuildHash(FALLBACK_VERSION)
  }
}
