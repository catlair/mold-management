// Web 版 Supabase 直连客户端（生产浏览器版）。
// 仅用 anon/publishable key + 员工账号登录（authenticated 角色受 RLS 约束），
// 不内置账号密码。会话自动持久化到 localStorage。
import { createClient, type SupabaseClient } from '@supabase/supabase-js'
import { reportDiagnostics } from '../utils/diagReport'

// 构建期注入：vite 以 --mode web 构建时从 .env.web 读取（.env.web 不进 git，
// 模板见 .env.web.example；部署用 scripts/deploy-mobile-web.ps1）。
const SUPABASE_URL = (import.meta.env.VITE_SUPABASE_URL as string | undefined) || ''
const SUPABASE_PUBLISHABLE_KEY = (import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY as string | undefined) || ''
/** 供直连 fetch（绕过 supabase-js 的最小头请求）使用的 publishable key。 */
export function getPublishableKey(): string {
  return SUPABASE_PUBLISHABLE_KEY
}
export function getSupabaseRestUrl(): string {
  return SUPABASE_URL
}

/** 任意错误对象转可读文本（避免 String(非 Error 对象) 得到 [object Object]）。 */
export function errText(e: unknown): string {
  if (e == null) return ''
  if (e instanceof Error) return e.message
  if (typeof e === 'string') return e
  if (typeof e === 'object') {
    const m = (e as { message?: unknown }).message
    if (typeof m === 'string' && m) return m
    try {
      return JSON.stringify(e)
    } catch {
      /* fallthrough */
    }
  }
  return String(e)
}

/**
 * 最小头 REST 直连写（POST/PATCH/DELETE）——绕开 supabase-js 写请求：
 * 壳内（Tauri Android WebView）实测 supabase-js 带 Prefer/扩展头的写请求稳定
 * `Failed to fetch`（GET 与最小头 POST 均正常），因此写一律走本函数：
 * 只带 apikey + Authorization + Content-Type，不含任何 Prefer/accept-profile 扩展头。
 * 网络层失败原样抛 TypeError（调用方按瞬态入队重试）。
 */
export async function minimalRest(
  method: 'POST' | 'PATCH' | 'DELETE',
  pathAndQuery: string,
  body?: unknown,
): Promise<{ ok: boolean; status: number; text: string }> {
  const session = (await getSupabase().auth.getSession()).data.session
  const headers: Record<string, string> = { apikey: getPublishableKey() }
  if (session?.access_token) headers['Authorization'] = `Bearer ${session.access_token}`
  let payload: BodyInit | undefined
  if (body !== undefined) {
    headers['Content-Type'] = 'application/json'
    payload = JSON.stringify(body)
  }
  const r = await fetch(`${getSupabaseRestUrl()}${pathAndQuery}`, { method, headers, body: payload })
  const text = await r.text().catch(() => '')
  return { ok: r.ok, status: r.status, text }
}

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
    // 壳内（Tauri Android WebView）实测：带 supabase-js 扩展头（x-client-info / x-supabase-api-version
    // / accept-profile）的写请求（POST/DELETE）会稳定 Failed to fetch，而 GET 与最小头 POST 正常
    // （诊断自检 GET=200 POST=404，卸载重装后依旧）。故非 GET 请求网络失败时，自动剥掉扩展头
    // 用最小头重试一次；成功也上报一次，便于确认壳内环境命中此问题。
    let fallbackReported = false
    const timeoutFetch = (input: RequestInfo | URL, init?: RequestInit): Promise<Response> => {
      const controller = new AbortController()
      const timer = setTimeout(() => controller.abort(), TIMEOUT_MS)
      const merged: RequestInit = { ...(init ?? {}) }
      if (init?.signal) {
        init.signal.addEventListener('abort', () => controller.abort())
      }
      merged.signal = controller.signal
      return fetch(input, merged).catch(async (e) => {
        clearTimeout(timer)
        const isNetworkType = e instanceof TypeError
        const canRetry = init?.method && init.method !== 'GET' && isNetworkType
        if (!canRetry) throw e
        const h = new Headers(init?.headers)
        for (const name of ['x-client-info', 'x-supabase-api-version', 'accept-profile']) h.delete(name)
        const controller2 = new AbortController()
        const timer2 = setTimeout(() => controller2.abort(), TIMEOUT_MS)
        try {
          const retried = await fetch(input, { ...merged, headers: h, signal: controller2.signal })
          if (!fallbackReported) {
            fallbackReported = true
            reportDiagnostics('write', `minimal-header retry OK (primary Failed to fetch) ${init?.method} ${String(input).slice(-60)}`)
          }
          return retried
        } catch (e2) {
          reportDiagnostics('write', `minimal-header retry FAILED: ${init?.method} ${String(input).slice(-60)} err=${String(e2).slice(0, 80)}`)
          throw e2
        } finally {
          clearTimeout(timer2)
        }
      }).finally(() => clearTimeout(timer))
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

/** 诊断用：当前会话快照（邮箱 + access_token 是否存在），用于排查「写入请求变匿名」类问题。 */
export async function sessionSnapshotForDiag(): Promise<string> {
  try {
    const { data } = await getSupabase().auth.getSession()
    const s = data.session
    if (!s?.access_token) return 'session=none'
    return `email=${s.user?.email ?? '?'} tokenExp=${s.expires_at ? new Date(s.expires_at * 1000).toISOString() : '?'} expired=${s.expires_at ? s.expires_at * 1000 < Date.now() : '?'}`
  } catch (e) {
    return 'session-read-error: ' + String(e).slice(0, 80)
  }
}

/**
 * 网络自检：分别探测 GET 与 POST 两条通道（真实请求，浏览器自动处理 CORS）。
 * 壳内实测出现过「GET（同步读）正常、POST（写）一律 Failed to fetch」的分裂，
 * 此探针把两条通道的真实状态写进诊断，定位是网络、CORS 还是 WebView 栈问题。
 */
export async function networkSelfCheck(): Promise<string> {
  const probe = async (method: 'GET' | 'POST', url: string, body?: string): Promise<string> => {
    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(), 8000)
    try {
      const session = (await getSupabase().auth.getSession()).data.session
      const r = await fetch(url, {
        method,
        headers: {
          apikey: SUPABASE_PUBLISHABLE_KEY,
          ...(session?.access_token ? { Authorization: `Bearer ${session.access_token}` } : {}),
          ...(method === 'POST' ? { 'Content-Type': 'application/json' } : {}),
        },
        body: method === 'POST' ? body : undefined,
        signal: controller.signal,
      })
      return String(r.status)
    } catch (e) {
      return 'FAIL:' + String(e).slice(0, 40)
    } finally {
      clearTimeout(timer)
    }
  }
  const get = await probe('GET', `${SUPABASE_URL}/rest/v1/screw_spec?select=id&limit=1`)
  // POST 探针：调用不存在的 RPC——预期 404/PGRST202（管道通、函数不存在），网络层失败则 FAIL
  const post = await probe(
    'POST',
    `${SUPABASE_URL}/rest/v1/rpc/__network_selfcheck__`,
    JSON.stringify({}),
  )
  return `GET=${get} POST=${post}`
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
