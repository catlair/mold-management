import { computed, ref } from 'vue'

export type ThemeMode = 'light' | 'dark' | 'system'

const THEME_KEY = 'mold-mobile-theme'
const themeMode = ref<ThemeMode>('system')
const systemPrefersDark = ref(false)
let initialized = false

function currentDark(): boolean {
  return themeMode.value === 'dark' || (themeMode.value === 'system' && systemPrefersDark.value)
}

function syncDocumentTheme() {
  if (typeof document === 'undefined') return
  const dark = currentDark()
  // 业务自定义变量依赖 td-theme-dark；TDesign 组件库暗色要求 t-theme-dark（官方选择器）。
  // 三者同步切换，确保自绘组件 + TDesign 组件均正确响应暗黑。
  document.documentElement.classList.toggle('dark', dark)
  document.documentElement.classList.toggle('td-theme-dark', dark)
  document.documentElement.classList.toggle('t-theme-dark', dark)
  document.documentElement.style.colorScheme = dark ? 'dark' : 'light'
}

export function initializeTheme() {
  if (initialized || typeof window === 'undefined') return

  const media = window.matchMedia('(prefers-color-scheme: dark)')
  systemPrefersDark.value = media.matches
  const saved = window.localStorage.getItem(THEME_KEY)
  themeMode.value = saved === 'light' || saved === 'dark' || saved === 'system' ? saved : 'system'
  syncDocumentTheme()

  media.addEventListener('change', (e) => {
    systemPrefersDark.value = e.matches
    if (themeMode.value === 'system') syncDocumentTheme()
  })
  initialized = true
}

export function useTheme() {
  initializeTheme()

  const isDark = computed(() => currentDark())

  function setTheme(mode: ThemeMode) {
    themeMode.value = mode
    try {
      if (typeof window !== 'undefined') window.localStorage.setItem(THEME_KEY, mode)
    } catch {
      // 隐私模式/存储不可用时忽略，主题仅本次会话生效
    }
    syncDocumentTheme()
  }

  return { themeMode, isDark, setTheme }
}
