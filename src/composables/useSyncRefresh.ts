// 数据刷新通知（保留钩子）：纯本地版本无云端同步，本钩子当前为 no-op。
// 若未来新增本地数据变更广播事件，可在此注册并触发 reload。
export function useSyncRefresh(_reload: () => void): void {
  void _reload
}
