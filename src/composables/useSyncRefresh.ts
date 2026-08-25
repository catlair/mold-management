// 同步完成后的页面自动刷新：监听 sync.ts 广播的 `mold:data-synced` 事件，
// 触发页面的 loadData()（读本地持库得到最新数据），对齐移动端 SyncService.notifyListeners。
// 挂载时注册、卸载时移除，避免事件泄漏。
import { onMounted, onBeforeUnmount } from 'vue'

export function useSyncRefresh(reload: () => void): void {
  const onSynced = () => reload()
  onMounted(() => window.addEventListener('mold:data-synced', onSynced))
  onBeforeUnmount(() => window.removeEventListener('mold:data-synced', onSynced))
}
