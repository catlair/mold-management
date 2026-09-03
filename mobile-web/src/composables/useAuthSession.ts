import { ref } from 'vue'
import { webGetSession, webLogin, webLogout } from '../api/supabaseClient'
import { webSyncFromSupabase } from '../api/sync'
import { reportSyncError } from '../utils/syncError'

// 全局登录会话状态（模块级单例，所有页面共享）：
// 未登录时本地持库照常使用（离线只读），仅云端同步受限。
const loggedIn = ref(false)
const email = ref<string | null>(null)
let initialized = false
// init 超时/失败（弱网、Supabase 不可达）：不确认登录状态，放行离线浏览而非强制跳登录页。
const initFailed = ref(false)
// 用户主动选择“先不登录”：一旦设置，本次会话内不再强制跳登录页。
const skipped = ref(false)

// 会话恢复的兜底超时：auth.getSession 本地即时返回，只有 token 刷新/网络异常才会久拖，
// 超时后按 init 失败处理，避免路由守卫无限等待白屏。
const INIT_TIMEOUT_MS = 5000

function withTimeout<T>(p: Promise<T>, ms: number): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('init timeout')), ms)
    p.then(
      (v) => {
        clearTimeout(timer)
        resolve(v)
      },
      (e) => {
        clearTimeout(timer)
        reject(e)
      },
    )
  })
}

export function useAuthSession() {
  /** 从 Supabase 拉取最新会话状态（登录/退出/启动后恢复时调用）。 */
  async function refresh() {
    try {
      const session = await webGetSession()
      loggedIn.value = session.logged_in
      email.value = session.email
    } catch {
      loggedIn.value = false
      email.value = null
    }
  }

  /** 惰性初始化：应用启动后首次访问时拉取一次会话状态；已登录则自动从云端同步本地持库。 */
  async function init() {
    if (initialized) return
    initialized = true
    try {
      await withTimeout(refresh(), INIT_TIMEOUT_MS)
    } catch {
      initFailed.value = true
    }
    if (loggedIn.value) {
      // 离线时跳过自动同步（避免三轮重试空转），联网后的轮次会正常拉取
      if (typeof navigator === 'undefined' || navigator.onLine !== false) {
        webSyncFromSupabase().catch((e) => reportSyncError(e))
      }
    }
  }

  /** 是否已确定未登录（会话状态已确认且未登录；init 失败时不算确认，放行离线浏览）。 */
  function isConfirmedLoggedOut() {
    return initialized && !initFailed.value && !loggedIn.value
  }

  /** 用户主动选择“先不登录”：放行业务页面，本次会话不再强制跳转。 */
  function skipLogin() {
    skipped.value = true
  }

  /** 员工账号登录。返回 null 表示成功；失败返回错误信息（供页面就地提示）。 */
  async function login(username: string, password: string): Promise<string | null> {
    try {
      const err = await webLogin(username, password)
      if (err) return err
      const session = await webGetSession()
      loggedIn.value = true
      email.value = session.email
      // 登录成功后触发从云端同步（fire-and-forget，sync-bar 展示进度）；离线时跳过
      if (typeof navigator === 'undefined' || navigator.onLine !== false) {
        webSyncFromSupabase().catch((e) => reportSyncError(e))
      }
      return null
    } catch (error) {
      return error instanceof Error ? error.message : String(error)
    }
  }

  /** 退出登录：清空会话状态；本地持库保留（离线只读），同步暂停。 */
  async function logout() {
    try {
      await webLogout()
    } catch {
      // 退出失败不阻塞本地状态清空
    } finally {
      loggedIn.value = false
      email.value = null
    }
  }

  return { loggedIn, email, init, refresh, login, logout, isConfirmedLoggedOut, skipLogin, skipped }
}
