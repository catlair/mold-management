// 全局待同步队列状态：轮询 outbox 队列深度（localStorage，读取廉价），
// 供 App 常驻横幅展示「N 条变更仅保存在本机」——写入失败/离线入队绝不能只靠一次性
// toast 提示（用户可能没看清），必须有一个持续可见的状态直到队列清零。
import { onMounted, onBeforeUnmount, ref } from 'vue'
import { pendingCount } from '../api/outbox'

export function usePendingOps(): { pending: typeof pendingCountRef } {
  const pendingCountRef = ref(0)
  let timer = 0

  async function refresh() {
    try {
      pendingCountRef.value = pendingCount()
    } catch {
      pendingCountRef.value = 0
    }
  }

  onMounted(() => {
    void refresh()
    timer = window.setInterval(refresh, 3000)
    // 同步完成/状态变化时立即刷新（队列深度可能已变）
    window.addEventListener('mold:data-synced', refresh)
    window.addEventListener('mold:sync-status', refresh)
  })
  onBeforeUnmount(() => {
    clearInterval(timer)
    window.removeEventListener('mold:data-synced', refresh)
    window.removeEventListener('mold:sync-status', refresh)
  })

  return { pending: pendingCountRef }
}
