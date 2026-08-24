// Web 版 Supabase 直连客户端（生产浏览器版）。
// 仅用 anon/publishable key + 员工账号登录（authenticated 角色受 RLS 约束），
// 不内置账号密码。会话自动持久化到 localStorage。
import { createClient, type SupabaseClient } from '@supabase/supabase-js'

// 构建期注入：vite 以 --mode web 构建时从 .env.web 读取（见 vite.config.ts / build-web.ps1）。
// 与 Flutter PWA 的 --dart-define=SUPABASE_URL 思路一致，key 不进 git。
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
    client = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
      auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
    })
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
    return error ? error.message : null
  } catch (e) {
    return e instanceof Error ? e.message : String(e)
  }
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

/** 登出（清除本地会话）。 */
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
