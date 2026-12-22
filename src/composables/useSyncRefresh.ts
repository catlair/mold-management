// 数据刷新后的页面自动重载：监听 `mold:data-synced` 事件，
// 触发页面的 loadData()（读本地 SQLite 得到最新数据）。
// 挂载时注册、卸载时移除，避免事件泄漏。
//
// 纯本地版本的广播方：数据包导入 / Excel 导入 / 备份恢复等整批落库操作完成后广播。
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
