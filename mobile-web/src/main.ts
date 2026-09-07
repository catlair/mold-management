import { createApp } from 'vue'
import TDesign from 'tdesign-vue-next'
import 'tdesign-vue-next/es/style/index.css'
import './style.css'
import App from './App.vue'
import router from './router'
import { initializeTheme } from './composables/useTheme'
import { initializeFontScale } from './composables/useFontScale'
import { initWebAutoBackup } from './api/autoBackup'
import { initAttachmentCacheKeeper } from './api/attachments'
import { isTauri } from './utils/isTauri'

// 在应用挂载前同步主题与字号档位，避免启动闪烁 / 字号突变。
initializeTheme()
initializeFontScale()

const app = createApp(App)

// 全局错误处理：避免单个页面崩溃导致整棵组件树卸载。
app.config.errorHandler = (err, instance, info) => {
  console.error('[vue-error]', info, err)
  const target = instance?.$options?.name ?? instance?.$el?.nodeName
  console.error('[vue-error] component:', target)
}

app.use(TDesign)
app.use(router)
// 等首次导航完成（路由守卫内会恢复登录会话，可能重定向到 /login）再挂载，
// 避免 #app-loading 遮罩先移除、视图尚未就绪造成的白屏。
router.isReady().then(() => {
  app.mount('#app')
  // 移除启动遮罩（index.html 中的 #app-loading），避免遮住已挂载的应用。
  document.getElementById('app-loading')?.remove()
})

// 启动 Web 自动备份：监听首轮同步完成事件做启动快照 + 按配置间隔定时快照。
initWebAutoBackup()
// 附件缓存后台对账：启动/同步后按云端全集清理本地多余缓存（多删/删除传播），并温和预热最近规格图片。
// 读取路径的双门校验在 shared/src/api/attachments.ts 内自洽，无需此处额外配置。
initAttachmentCacheKeeper()

// App 壳内：前端热更初始化（声明 bundle 健康 + 静默检查下载，见 utils/hotUpdate.ts）。
// Web PWA 走 Service Worker autoUpdate，无需此流程。
if (isTauri()) {
  import('./utils/hotUpdate')
    .then(({ setupHotUpdate }) => setupHotUpdate())
    .catch(() => {})
}
