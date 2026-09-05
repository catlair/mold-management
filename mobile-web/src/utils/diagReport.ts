// 云端失败自动上报：登录/同步网络错误除本地弹窗复制外，
// 还会 fire-and-forget 写入 Supabase app_diagnostics 表（RLS 仅允许插入，select 需服务端 key），
// 开发者可直接从后台读取，免去用户手动复制转发（尤其壳内 WebView 网络问题）。
const DIAG_URL = (import.meta.env.VITE_SUPABASE_URL as string | undefined) || ''
const DIAG_KEY = (import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY as string | undefined) || ''

export function reportDiagnostics(category: 'login' | 'sync' | 'update' | 'write', message: string): void {
  if (!DIAG_URL || !DIAG_KEY || typeof fetch === 'undefined') return
  const payload = {
    category,
    version: (typeof __APP_VERSION__ !== 'undefined' ? __APP_VERSION__ : '') || '',
    origin: typeof location !== 'undefined' ? location.origin : '',
    message: String(message).slice(0, 2000),
  }
  // fire-and-forget：上报失败绝不能反过来影响业务
  fetch(`${DIAG_URL}/rest/v1/app_diagnostics`, {
    method: 'POST',
    headers: {
      apikey: DIAG_KEY,
      Authorization: `Bearer ${DIAG_KEY}`,
      'Content-Type': 'application/json',
      Prefer: 'return=minimal',
    },
    body: JSON.stringify(payload),
  }).catch(() => {})
}
