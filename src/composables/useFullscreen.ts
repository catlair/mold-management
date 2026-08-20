import { ref, onMounted, onUnmounted } from 'vue'
import { getCurrentWindow } from '@tauri-apps/api/window'
import { showDetailedError } from '../utils/errorFeedback'
import { isTauriEnvironment } from '../api'

/**
 * 统一全屏逻辑：状态、切换、ESC 退出、退出按钮
 * 供各管理页面共用，避免重复实现。
 * 非 Tauri 环境（浏览器 mock 预览）下静默降级，不调用 Tauri API、不弹报错。
 */
export function useFullscreen() {
  const isFullscreen = ref(false)
  const isTauri = isTauriEnvironment()

  async function toggleFullscreen() {
    if (!isTauri) return
    const next = !isFullscreen.value
    isFullscreen.value = next
    try {
      await getCurrentWindow().setFullscreen(next)
    } catch (error) {
      isFullscreen.value = !next
      showDetailedError(next ? '进入全屏' : '退出全屏', error)
    }
  }

  function onKeydown(e: KeyboardEvent) {
    if (e.key === 'Escape' && isFullscreen.value) {
      toggleFullscreen()
    }
  }

  onMounted(async () => {
    if (isTauri) {
      try {
        isFullscreen.value = await getCurrentWindow().isFullscreen()
      } catch (error) {
        showDetailedError('读取全屏状态', error)
      }
    }
    document.addEventListener('keydown', onKeydown)
  })

  onUnmounted(() => {
    document.removeEventListener('keydown', onKeydown)
  })

  return { isFullscreen, toggleFullscreen }
}
