import { ref } from 'vue'
import { supabaseApi } from '../api'

// 全局登录会话状态（模块级单例，所有页面共享）：
// 未登录时本地数据照常使用，仅云端同步能力受限（自动跳过或触发时提示登录）。
const loggedIn = ref(false)
const email = ref<string | null>(null)
let initialized = false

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
  }

  /** 员工账号登录。返回 null 表示成功；失败返回错误信息（供页面就地提示）。 */
  async function login(username: string, password: string): Promise<string | null> {
    try {
      const result = await supabaseApi.login(username, password)
      loggedIn.value = true
      email.value = result.email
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

  return { loggedIn, email, init, refresh, login, logout }
}
