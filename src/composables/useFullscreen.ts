import { ref, onMounted, onUnmounted } from 'vue'
import { getCurrentWindow } from '@tauri-apps/api/window'
import { showDetailedError } from '../utils/errorFeedback'
import { isTauriEnvironment } from '../api'

/**
 * 统一全屏逻辑：状态、切换、ESC 退出、退出按钮
 * 供各管理页面共用，避免重复实现。
 * - Tauri 环境：使用窗口原生全屏（getCurrentWindow().setFullscreen）。
 * - 浏览器环境（PC Web）：使用原生 Fullscreen API；监听 fullscreenchange
 *   同步状态，ESC 退出由浏览器原生处理。
 */
export function useFullscreen() {
  const isFullscreen = ref(false)
  const isTauri = isTauriEnvironment()

  // 浏览器环境：监听原生全屏状态变化（进入/ESC 退出都会触发）
  function onFullscreenChange() {
    isFullscreen.value = !!document.fullscreenElement
  }

  async function toggleFullscreen() {
    const next = !isFullscreen.value
    if (isTauri) {
      isFullscreen.value = next
      try {
        await getCurrentWindow().setFullscreen(next)
      } catch (error) {
        isFullscreen.value = !next
        showDetailedError(next ? '进入全屏' : '退出全屏', error)
      }
      return
    }
    // 浏览器环境：使用原生 Fullscreen API
    try {
      if (next) {
        await document.documentElement.requestFullscreen()
      } else if (document.fullscreenElement) {
        await document.exitFullscreen()
      }
    } catch (error) {
      showDetailedError(next ? '进入全屏' : '退出全屏', error)
    }
  }

  function onKeydown(e: KeyboardEvent) {
    // ESC 仅在 Tauri 下手动切换；浏览器原生 ESC 已能退出全屏
    if (e.key === 'Escape' && isTauri && isFullscreen.value) {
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
    } else {
      document.addEventListener('fullscreenchange', onFullscreenChange)
    }
    document.addEventListener('keydown', onKeydown)
  })

  onUnmounted(() => {
    document.removeEventListener('keydown', onKeydown)
    document.removeEventListener('fullscreenchange', onFullscreenChange)
  })

  return { isFullscreen, toggleFullscreen }
}
