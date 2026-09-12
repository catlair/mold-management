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

// ---- Web PWA：Service Worker 手工注册 ----
// 不用 vite-plugin-pwa 注入的固定 /sw.js：CF 边缘对无版本 URL 会长期 HIT 旧副本（no-cache 不回源，
// 曾导致手机端 SW 更新检查永远拿旧脚本、新版本发布不生效）。注册 URL 带 ?v=<构建号>——
// 每次部署必然变化，边缘缓存键含 query 必 MISS；Worker 对 /sw.js 一律 200 + no-store 直出。
// 注意：SW 脚本禁止经重定向下发（浏览器规范），所以只能走「版本化 URL」而非 307。
if (!isTauri() && 'serviceWorker' in navigator) {
  const swUrl = `/sw.js?v=${__SW_BUILD__}`
  navigator.serviceWorker.register(swUrl, { scope: '/' }).catch((e) => {
    console.warn('[sw] 注册失败', e)
  })
  // 新 SW 激活接管页面（skipWaiting + clientsClaim）时整页刷新一次，立即用上新 precache。
  // 仅在「本次加载已被旧 SW 控制」时刷新（首次注册不刷，避免死循环）。
  if (navigator.serviceWorker.controller) {
    let reloaded = false
    navigator.serviceWorker.addEventListener('controllerchange', () => {
      if (reloaded) return
      reloaded = true
      window.location.reload()
    })
  }
}
