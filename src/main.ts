import { createApp } from 'vue'
import TDesign from 'tdesign-vue-next'
import 'tdesign-vue-next/es/style/index.css'
import './style.css'
import './assets/print.css'
import App from './App.vue'
import router from './router'
import ConfigurableTable from './components/ConfigurableTable.vue'
import ConfigurableTTable from './components/ConfigurableTTable.vue'
import { initializeTheme } from './composables/useTheme'

// 在应用挂载前同步主题，避免启动时出现浅色闪烁
initializeTheme()

const app = createApp(App)

// 全局错误处理：捕获组件渲染 / 生命周期中的未捕获异常，
// 避免单个页面崩溃导致整棵组件树卸载（侧边栏白屏）。
// 同时把错误打到控制台，便于定位问题页面。
app.config.errorHandler = (err, instance, info) => {
  console.error('[vue-error]', info, err)
  const target = instance?.$options?.name ?? instance?.$el?.nodeName
  console.error('[vue-error] component:', target)
}
app.config.warnHandler = (msg) => {
  // 保留原生 warning，避免静默吞掉可定位的警告
  console.warn('[vue-warn]', msg)
}

app.use(TDesign)
app.component('ConfigurableTable', ConfigurableTable)
app.component('ConfigurableTTable', ConfigurableTTable)
app.use(router)
app.mount('#app')
