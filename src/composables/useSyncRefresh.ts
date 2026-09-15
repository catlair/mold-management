// 同步完成后的页面自动刷新：监听 `mold:data-synced` 事件，
// 触发页面的 loadData()（读本地持库得到最新数据），对齐移动端 SyncService.notifyListeners。
// 挂载时注册、卸载时移除，避免事件泄漏。
//
// 广播方共三处，缺任一处就会表现为「同步成功，但列表还停在同步前的旧数据」：
// - Web 端：shared/api/sync.ts 在同步轮内广播（前端无需再转发）；
// - 桌面端手动拉取：api/index.ts 的 supabaseApi.pull（invoke 完成后广播）；
// - 桌面端启动自动同步：Rust 侧只 emit Tauri 事件 sync-status，由 App.vue 转发成本事件。
import { onMounted, onBeforeUnmount } from 'vue'

/** 广播「本地数据已变化」，所有挂载中的列表页据此重载。 */
export function notifyDataSynced(total?: number): void {
  window.dispatchEvent(new CustomEvent('mold:data-synced', { detail: { total } }))
}

export function useSyncRefresh(reload: () => void): void {
  const onSynced = () => reload()
  onMounted(() => window.addEventListener('mold:data-synced', onSynced))
  onBeforeUnmount(() => window.removeEventListener('mold:data-synced', onSynced))
}
