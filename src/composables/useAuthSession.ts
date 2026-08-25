import { ref } from 'vue'
import { supabaseApi, isTauriEnvironment } from '../api'
import { webSyncFromSupabase } from '../api/web/sync'

// 全局登录会话状态（模块级单例，所有页面共享）：
// 未登录时本地数据照常使用，仅云端同步能力受限（自动跳过或触发时提示登录）。
const loggedIn = ref(false)
const email = ref<string | null>(null)
let initialized = false
// 用户主动选择“先不登录”：一旦设置，本次会话内不再强制跳登录页。
const skipped = ref(false)

export function useAuthSession() {
  /** 从后端拉取最新会话状态（登录/退出/启动后恢复时调用）。 */
  async function refresh() {
    try {
      const session = await supabaseApi.getSession()
      loggedIn.value = session.logged_in
      email.value = session.email
    } catch {
      loggedIn.value = false
      email.value = null
    }
  }

  /** 惰性初始化：应用启动后首次访问时拉取一次会话状态，之后直接使用缓存。 */
  async function init() {
    if (initialized) return
    initialized = true
    await refresh()
    // Web 分支：启动后已登录则自动从云端同步本地持库（对齐桌面端 auto_pull_supabase）。
    if (!isTauriEnvironment() && loggedIn.value) {
      webSyncFromSupabase().catch(() => {})
    }
  }

  /** 是否已确定未登录（已向后端确认过一次会话状态）。 */
  function isConfirmedLoggedOut() {
    return initialized && !loggedIn.value
  }

  /** 用户主动选择“先不登录”：放行业务页面，本次会话不再强制跳转。 */
  function skipLogin() {
    skipped.value = true
  }

  /** 员工账号登录。返回 null 表示成功；失败返回错误信息（供页面就地提示）。 */
  async function login(username: string, password: string): Promise<string | null> {
    try {
      const result = await supabaseApi.login(username, password)
      loggedIn.value = true
      email.value = result.email
      // Web 分支：登录成功后触发从云端同步（fire-and-forget，sync-bar 展示进度）。
      if (!isTauriEnvironment()) {
        webSyncFromSupabase().catch(() => {})
      }
      return null
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      // Tauri invoke 错误可能带「login_supabase: 」前缀，去掉以便就地展示。
      const cleaned = message.replace(/^[^:]*:\s*/, '')
      return cleaned || '登录失败，请重试'
    }
  }

  /** 退出登录：清空会话状态与后端持久化会话，云端同步暂停。 */
  async function logout() {
    try {
      await supabaseApi.logout()
    } catch {
      // 退出失败不阻塞本地状态清空
    } finally {
      loggedIn.value = false
      email.value = null
    }
  }

  return { loggedIn, email, init, refresh, login, logout, isConfirmedLoggedOut, skipLogin, skipped }
}
