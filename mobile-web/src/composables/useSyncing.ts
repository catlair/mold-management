// 全局同步进行中状态：监听 sync.ts 广播的 mold:sync-status 事件。
// sync 开始 → true；done / error → false。供页面显示「云端同步中」提示，
// 避免本地旧数据（同步完成前）被用户误认为最终结果。
import { onMounted, onBeforeUnmount, ref } from 'vue'

export function useSyncing(): { syncing: typeof syncing } {
  const syncing = ref(false)

  function onStatus(e: Event) {
    const status = (e as CustomEvent).detail?.status
    if (status === 'syncing') syncing.value = true
    else if (status === 'done' || status === 'error') syncing.value = false
  }

  onMounted(() => window.addEventListener('mold:sync-status', onStatus))
  onBeforeUnmount(() => window.removeEventListener('mold:sync-status', onStatus))

  return { syncing }
}
