import { computed, ref } from 'vue'
import { invoke } from '@tauri-apps/api/core'
import { getCurrentWindow } from '@tauri-apps/api/window'
import { isTauriEnvironment } from '../api'

export type ThemeMode = 'light' | 'dark' | 'system'

export type ThemeHue = 'blue' | 'indigo' | 'teal' | 'green' | 'purple' | 'warm'

export interface HuePalette {
  value: ThemeHue
  label: string
  /** 浅色模式主色预览 */
  preview: string
  /** 深色模式主色预览 */
  previewDark: string
  /** 应用到 :root 的 CSS 变量集合 */
  vars: {
    light: Record<string, string>
    dark: Record<string, string>
  }
}

export const HUE_OPTIONS: HuePalette[] = [
  {
    value: 'blue',
    label: '蓝',
    preview: '#0052d9',
    previewDark: '#366ef4',
    vars: {
      light: {
        '--primary': '#315ea8',
        '--primary-light': '#4774bc',
        '--td-brand-color': '#0052d9',
        '--td-brand-color-hover': '#366ef4',
        '--td-brand-color-active': '#0052d9',
        '--td-brand-color-light': '#d9e1ff',
        '--td-brand-color-light-hover': '#e8f3ff',
        '--td-brand-color-dark': '#0047b8',
        '--td-brand-color-focused': '#d9e1ff',
      },
      dark: {
        '--primary': '#7ca1dc',
        '--primary-light': '#99b8e6',
        '--td-brand-color': '#366ef4',
        '--td-brand-color-hover': '#0052d9',
        '--td-brand-color-active': '#366ef4',
        '--td-brand-color-light': '#001f61',
        '--td-brand-color-light-hover': '#001043',
        '--td-brand-color-dark': '#6e9fff',
        '--td-brand-color-focused': '#00338a',
      },
    },
  },
  {
    value: 'indigo',
    label: '靛',
    preview: '#3b5bdb',
    previewDark: '#748ffc',
    vars: {
      light: {
        '--primary': '#3b5bdb',
        '--primary-light': '#5c77e0',
        '--td-brand-color': '#3b5bdb',
        '--td-brand-color-hover': '#5c77e0',
        '--td-brand-color-active': '#2f49b8',
        '--td-brand-color-light': '#dbe4ff',
        '--td-brand-color-light-hover': '#e7eeff',
        '--td-brand-color-dark': '#2f49b8',
        '--td-brand-color-focused': '#dbe4ff',
      },
      dark: {
        '--primary': '#91a7ff',
        '--primary-light': '#aebcff',
        '--td-brand-color': '#748ffc',
        '--td-brand-color-hover': '#5c77e0',
        '--td-brand-color-active': '#748ffc',
        '--td-brand-color-light': '#2f49b8',
        '--td-brand-color-light-hover': '#2a419f',
        '--td-brand-color-dark': '#91a7ff',
        '--td-brand-color-focused': '#3b5bdb',
      },
    },
  },
  {
    value: 'teal',
    label: '青',
    preview: '#12b2a3',
    previewDark: '#3ddbd9',
    vars: {
      light: {
        '--primary': '#0d9488',
        '--primary-light': '#14b8a6',
        '--td-brand-color': '#12b2a3',
        '--td-brand-color-hover': '#14b8a6',
        '--td-brand-color-active': '#0d9488',
        '--td-brand-color-light': '#ccfbf1',
        '--td-brand-color-light-hover': '#dbfaf4',
        '--td-brand-color-dark': '#0f766e',
        '--td-brand-color-focused': '#ccfbf1',
      },
      dark: {
        '--primary': '#5eead4',
        '--primary-light': '#99f6e4',
        '--td-brand-color': '#3ddbd9',
        '--td-brand-color-hover': '#2ab7b5',
        '--td-brand-color-active': '#3ddbd9',
        '--td-brand-color-light': '#0f766e',
        '--td-brand-color-light-hover': '#115e59',
        '--td-brand-color-dark': '#5eead4',
        '--td-brand-color-focused': '#12b2a3',
      },
    },
  },
  {
    value: 'green',
    label: '绿',
    preview: '#2ba471',
    previewDark: '#4fd08a',
    vars: {
      light: {
        '--primary': '#2f9e5f',
        '--primary-light': '#3fb976',
        '--td-brand-color': '#2ba471',
        '--td-brand-color-hover': '#3fb976',
        '--td-brand-color-active': '#218557',
        '--td-brand-color-light': '#d7f5e3',
        '--td-brand-color-light-hover': '#e2f8eb',
        '--td-brand-color-dark': '#218557',
        '--td-brand-color-focused': '#d7f5e3',
      },
      dark: {
        '--primary': '#62d996',
        '--primary-light': '#8ae6b1',
        '--td-brand-color': '#4fd08a',
        '--td-brand-color-hover': '#3bb374',
        '--td-brand-color-active': '#4fd08a',
        '--td-brand-color-light': '#218557',
        '--td-brand-color-light-hover': '#1c7049',
        '--td-brand-color-dark': '#62d996',
        '--td-brand-color-focused': '#2ba471',
      },
    },
  },
  {
    value: 'purple',
    label: '紫',
    preview: '#7c3aed',
    previewDark: '#a78bfa',
    vars: {
      light: {
        '--primary': '#7c3aed',
        '--primary-light': '#9657f5',
        '--td-brand-color': '#7c3aed',
        '--td-brand-color-hover': '#9657f5',
        '--td-brand-color-active': '#6630c9',
        '--td-brand-color-light': '#f0e7fe',
        '--td-brand-color-light-hover': '#f5edff',
        '--td-brand-color-dark': '#6630c9',
        '--td-brand-color-focused': '#f0e7fe',
      },
      dark: {
        '--primary': '#b197fc',
        '--primary-light': '#c9b8fe',
        '--td-brand-color': '#a78bfa',
        '--td-brand-color-hover': '#8b6cf0',
        '--td-brand-color-active': '#a78bfa',
        '--td-brand-color-light': '#6630c9',
        '--td-brand-color-light-hover': '#5a29b5',
        '--td-brand-color-dark': '#b197fc',
        '--td-brand-color-focused': '#7c3aed',
      },
    },
  },
  {
    value: 'warm',
    label: '暖橙',
    preview: '#e8642c',
    previewDark: '#f28b55',
    vars: {
      light: {
        '--primary': '#d95420',
        '--primary-light': '#e8642c',
        '--td-brand-color': '#e8642c',
        '--td-brand-color-hover': '#f07a44',
        '--td-brand-color-active': '#c94a1e',
        '--td-brand-color-light': '#ffe8d9',
        '--td-brand-color-light-hover': '#ffefe3',
        '--td-brand-color-dark': '#c94a1e',
        '--td-brand-color-focused': '#ffe8d9',
      },
      dark: {
        '--primary': '#f5916a',
        '--primary-light': '#f8ab8d',
        '--td-brand-color': '#f28b55',
        '--td-brand-color-hover': '#dd7a44',
        '--td-brand-color-active': '#f28b55',
        '--td-brand-color-light': '#c94a1e',
        '--td-brand-color-light-hover': '#b13f1a',
        '--td-brand-color-dark': '#f5916a',
        '--td-brand-color-focused': '#e8642c',
      },
    },
  },
]

const THEME_KEY = 'mold-management-theme'
const HUE_KEY = 'mold-management-hue'
const themeMode = ref<ThemeMode>('system')
const hue = ref<ThemeHue>('blue')
const systemPrefersDark = ref(false)
let initialized = false
let mediaQuery: MediaQueryList | null = null

function isThemeMode(value: string | null): value is ThemeMode {
  return value === 'light' || value === 'dark' || value === 'system'
}

function isThemeHue(value: string | null): value is ThemeHue {
  return HUE_OPTIONS.some((o) => o.value === value)
}

function currentDark(): boolean {
  return themeMode.value === 'dark' || (themeMode.value === 'system' && systemPrefersDark.value)
}

function applyHueVars(dark: boolean) {
  if (typeof document === 'undefined') return
  const palette = HUE_OPTIONS.find((o) => o.value === hue.value) ?? HUE_OPTIONS[0]
  const vars = dark ? palette.vars.dark : palette.vars.light
  const root = document.documentElement
  for (const [key, value] of Object.entries(vars)) {
    root.style.setProperty(key, value)
  }
  root.style.setProperty('--hue-preview', dark ? palette.previewDark : palette.preview)
}

function syncDocumentTheme() {
  if (typeof document === 'undefined') return
  const dark = currentDark()
  // 业务自定义 CSS 变量使用 `.dark`；TDesign 组件库暗色要求 `td-theme-dark` 类。
  // 两个 class 同步切换，确保自定义变量与 TDesign 组件变量在同一套暗色下生效。
  document.documentElement.classList.toggle('dark', dark)
  document.documentElement.classList.toggle('td-theme-dark', dark)
  document.documentElement.dataset.theme = dark ? 'dark' : 'light'
  document.documentElement.dataset.hue = hue.value
  document.documentElement.style.colorScheme = dark ? 'dark' : 'light'
  applyHueVars(dark)
  // 原生窗口标题栏/边框跟随同一主题，避免深色界面配白色系统边框。
  // system 模式已由 currentDark() 解析为具体深浅；失败静默（旧版 Windows 可能不支持）。
  if (isTauriEnvironment()) {
    getCurrentWindow().setTheme(dark ? 'dark' : 'light').catch(() => {})
    invoke('set_window_theme_icon', { dark }).catch(() => {})
  }
}

function handleSystemThemeChange(event: MediaQueryListEvent) {
  systemPrefersDark.value = event.matches
  if (themeMode.value === 'system') syncDocumentTheme()
}

export function initializeTheme() {
  if (initialized || typeof window === 'undefined') return

  mediaQuery = window.matchMedia('(prefers-color-scheme: dark)')
  systemPrefersDark.value = mediaQuery.matches

  const savedMode = window.localStorage.getItem(THEME_KEY)
  themeMode.value = isThemeMode(savedMode) ? savedMode : 'system'
  const savedHue = window.localStorage.getItem(HUE_KEY)
  hue.value = isThemeHue(savedHue) ? savedHue : 'blue'
  syncDocumentTheme()

  mediaQuery.addEventListener('change', handleSystemThemeChange)
  initialized = true
}

export function useTheme() {
  initializeTheme()

  const isDark = computed(() => currentDark())

  function setTheme(mode: ThemeMode) {
    themeMode.value = mode
    if (typeof window !== 'undefined') window.localStorage.setItem(THEME_KEY, mode)
    syncDocumentTheme()
  }

  function setHue(value: ThemeHue) {
    hue.value = value
    if (typeof window !== 'undefined') window.localStorage.setItem(HUE_KEY, value)
    syncDocumentTheme()
  }

  return {
    themeMode,
    hue,
    isDark,
    hueOptions: HUE_OPTIONS,
    setTheme,
    setHue,
  }
}
