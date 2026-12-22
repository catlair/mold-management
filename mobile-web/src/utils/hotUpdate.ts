// App 壳内前端热更（tauri-plugin-hot-update）：APK 内嵌资源为基线，OTA bundle 下次冷启动生效。
// 插件侧 manifest minisign 签名校验 + sha256 完整性 + 坏包哈希黑名单回滚，安全由壳保证。
// 动态 import：插件模块仅在壳内被加载，Web PWA 构建产物不含其执行路径。

interface HotUpdateOutcome {
  status: 'staged' | 'upToDate' | 'available' | 'blacklisted' | 'shellTooOld' | 'alreadyStaged'
  version?: string
}

/** 启动初始化（仅壳内调用）：
 *  1. notifyAppReady：声明当前 bundle 健康（提交 last-known-good；对内置资源是无害 no-op），
 *     未 ack 的新包会被插件拉黑并在下次启动回滚，防止坏包变砖；
 *  2. 延迟静默检查+下载热更包（网络让路首屏），staged 后提示用户重启生效。 */
export async function setupHotUpdate(): Promise<void> {
  const { notifyAppReady, download } = await import('tauri-plugin-hot-update-api')
  notifyAppReady().catch(() => {})
  setTimeout(async () => {
    try {
      const outcome = (await download()) as unknown as HotUpdateOutcome
      if (outcome.status === 'staged') {
        const { DialogPlugin } = await import('tdesign-vue-next')
        const dialog = DialogPlugin.alert({
          header: '更新已就绪',
          body: '新版本已下载完成，完全退出 App 后重新打开即可生效。',
          confirmBtn: '知道了',
          onConfirm: () => dialog.destroy(),
        })
      }
    } catch {
      // 弱网/离线静默：下一轮启动再试
    }
  }, 8000)
}

/** 手动检查并下载热更包（More 页「检查更新」）。 */
export async function checkAndApplyHotUpdate(): Promise<HotUpdateOutcome> {
  const { download } = await import('tauri-plugin-hot-update-api')
  return (await download()) as unknown as HotUpdateOutcome
}
