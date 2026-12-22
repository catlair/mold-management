/**
 * 是否运行在 Tauri 壳内（Android/iOS App 或桌面调试窗口）。
 * Tauri v2 会向页面注入 __TAURI_INTERNALS__（withGlobalTauri 关闭时也存在）。
 * Web PWA（cy.thefish.icu）返回 false，用于按环境裁剪 Web 专属功能
 * （如强制刷新——Service Worker 仅存在于 Web PWA）。
 */
export function isTauri(): boolean {
  return typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window
}
