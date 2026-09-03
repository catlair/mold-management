// Web 版 Supabase 直连客户端（生产浏览器版）。
// 仅用 anon/publishable key + 员工账号登录（authenticated 角色受 RLS 约束），
// 不内置账号密码。会话自动持久化到 localStorage。
import { createClient, type SupabaseClient } from '@supabase/supabase-js'
import { reportDiagnostics } from '../utils/diagReport'

// 构建期注入：vite 以 --mode web 构建时从 .env.web 读取（.env.web 不进 git，
// 模板见 .env.web.example；部署用 scripts/deploy-mobile-web.ps1）。
const SUPABASE_URL = (import.meta.env.VITE_SUPABASE_URL as string | undefined) || ''
const SUPABASE_PUBLISHABLE_KEY = (import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY as string | undefined) || ''

let client: SupabaseClient | null = null
let initError: string | null = null

/** 是否已注入 Supabase 配置（构建时）。未配置时 Web 数据层不可用，回退 mock/提示配置。 */
export function webSupabaseConfigured(): boolean {
  return SUPABASE_URL.length > 0 && SUPABASE_PUBLISHABLE_KEY.length > 0
}

/** 获取 Supabase 客户端（懒加载单例）。未配置时抛错。 */
export function getSupabase(): SupabaseClient {
  if (!webSupabaseConfigured()) {
    throw new Error('Web 版未配置云端地址（构建时需注入 SUPABASE_URL）')
  }
  if (!client) {
    // 全局请求超时：本机网络栈挂起时（曾出现 8 小时转圈）最多 20s 失败，触发上层降级而非无限 pending。
    const TIMEOUT_MS = 20000
    const timeoutFetch = (input: RequestInfo | URL, init?: RequestInit): Promise<Response> => {
      const controller = new AbortController()
      const timer = setTimeout(() => controller.abort(), TIMEOUT_MS)
      const merged: RequestInit = { ...(init ?? {}) }
      if (init?.signal) {
        init.signal.addEventListener('abort', () => controller.abort())
      }
      merged.signal = controller.signal
      return fetch(input, merged).finally(() => clearTimeout(timer))
    }
    client = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
      auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
      fetch: timeoutFetch as unknown as typeof fetch,
    } as any)
  }
  if (initError) throw new Error(initError)
  return client
}

// ========== 登录 / 会话 ==========

export interface WebSessionView {
  logged_in: boolean
  email: string | null
}

/** 登录：账号映射为 username@mold.local（与桌面/移动端一致）。返回 null 成功，失败返回错误信息。 */
export async function webLogin(username: string, password: string): Promise<string | null> {
  try {
    const email = `${username.trim()}@mold.local`
    const { error } = await getSupabase().auth.signInWithPassword({ email, password })
    // 登录后的云端同步由 useAuthSession.login 触发（首轮无水位自动全量覆盖旧数据）。
    return error ? error.message : null
  } catch (e) {
    return await describeLoginFailure(e)
  }
}

/**
 * 网络层登录失败的诊断信息：拼接「实际请求的服务器 + 当前页面 origin + 直连探针」，
 * 用于区分「还在连旧的 supabase.co（构建/缓存陈旧）」vs「连代理被 CORS/网络拦截」。
 */
async function describeLoginFailure(e: unknown): Promise<string> {
  const err = e instanceof Error ? e : new Error(String(e))
  const base = (import.meta.env.VITE_SUPABASE_URL as string | undefined) || ''
  const origin = typeof window !== 'undefined' ? window.location.origin : '?'
  // 直连探针：不带复杂头、不打鉴权，只验证「这个 WebView 能否够到 /auth/v1/health」
  let probe = ''
  try {
    const ctrl = new AbortController()
    const timer = setTimeout(() => ctrl.abort(), 8000)
    const resp = await fetch(`${base}/auth/v1/health`, {
      headers: { apikey: SUPABASE_PUBLISHABLE_KEY },
      signal: ctrl.signal,
    })
    clearTimeout(timer)
    probe = `直连探针 HTTP ${resp.status}`
  } catch (pe) {
    probe = `直连探针失败：${pe instanceof Error ? pe.message : String(pe)}`
  }
  const status = (e as { status?: unknown }).status
  const parts = [
    `错误：${err.message}`,
    `请求服务器：${base || '（未注入，构建缺 .env）'}`,
    `页面来源：${origin}`,
    probe,
  ]
  if (status != null) parts.push(`HTTP ${String(status)}`)
  const joined = parts.join('｜')
  try {
    reportDiagnostics('login', joined)
  } catch {
    /* 忽略 */
  }
  return joined
}

/** 获取当前会话（未登录返回 logged_in=false）。 */
export async function webGetSession(): Promise<WebSessionView> {
  try {
    const { data } = await getSupabase().auth.getSession()
    const session = data.session
    return {
      logged_in: !!session?.access_token,
      email: session?.user?.email ?? null,
    }
  } catch {
    return { logged_in: false, email: null }
  }
}

/** 登出（清除本地会话；本地持库保留，供离线只读——与移动端 B1 方案一致）。 */
export async function webLogout(): Promise<void> {
  try {
    await getSupabase().auth.signOut()
  } catch {
    // 登出失败不阻塞
  }
}

/** 测试连接：读取螺丝规格表条数（与移动端 testConnection 一致）。 */
export async function webTestConnection(): Promise<number> {
  const { data, error } = await getSupabase().from('screw_spec').select('id')
  if (error) throw error
  return (data ?? []).length
}
