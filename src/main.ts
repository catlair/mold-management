import { createApp } from 'vue'
import TDesign from 'tdesign-vue-next'
import 'tdesign-vue-next/es/style/index.css'
import 'tdesign-vue-next/es/style/dark.css'
import './assets/print.css'
import App from './App.vue'
import router from './router'
import ConfigurableTable from './components/ConfigurableTable.vue'
import { initializeTheme } from './composables/useTheme'

// 在应用挂载前同步主题，避免启动时出现浅色闪烁
initializeTheme()

const app = createApp(App)

app.use(TDesign)
app.component('ConfigurableTable', ConfigurableTable)
app.use(router)
app.mount('#app')
