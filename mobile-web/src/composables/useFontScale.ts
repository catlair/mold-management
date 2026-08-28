import { ref } from 'vue'

export type FontScaleMode = 'small' | 'normal' | 'large'

const FONT_KEY = 'mold-mobile-font-scale'
const fontScale = ref<FontScaleMode>('large')

function applyFontScale() {
  if (typeof document === 'undefined') return
  const el = document.documentElement
  el.classList.remove('font-scale-small', 'font-scale-normal', 'font-scale-large')
  el.classList.add(`font-scale-${fontScale.value}`)
}

export function initializeFontScale() {
  if (typeof window === 'undefined') return
  const saved = window.localStorage.getItem(FONT_KEY)
  fontScale.value = saved === 'small' || saved === 'normal' || saved === 'large' ? saved : 'large'
  applyFontScale()
}

export function useFontScale() {
  initializeFontScale()

  function setFontScale(mode: FontScaleMode) {
    fontScale.value = mode
    try {
      if (typeof window !== 'undefined') window.localStorage.setItem(FONT_KEY, mode)
    } catch {
      // 隐私模式/存储不可用时忽略，字号仅本次会话生效
    }
    applyFontScale()
  }

  return { fontScale, setFontScale }
}
