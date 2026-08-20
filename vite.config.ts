import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import { execSync } from 'node:child_process'

// 构建指纹：注入 git 短哈希与 dev 启动时间，供侧边栏显示，
// 用于确认当前运行的实例是否为最新构建（避免「测的是旧版」之争）。
function getGitHash(): string {
  try {
    return execSync('git rev-parse --short HEAD', { stdio: ['ignore', 'pipe', 'ignore'] })
      .toString()
      .trim()
  } catch {
    return 'unknown'
  }
}

const BUILD_TIME = JSON.stringify(new Date().toISOString())
const GIT_HASH = JSON.stringify(getGitHash())

// https://vite.dev/config/
export default defineConfig({
  plugins: [vue()],
  define: {
    __BUILD_TIME__: BUILD_TIME,
    __GIT_HASH__: GIT_HASH,
  },
  // 强制绑定 IPv4 127.0.0.1：node 26 下 vite 默认解析 localhost 可能只绑 IPv6 [::1]，
  // 而 Tauri WebView2 访问 devUrl(http://localhost:5173) 走 IPv4 会被拒 → 无法加载 HTML。
  server: {
    host: '127.0.0.1',
    port: 5174,
    watch: {
      // 忽略 Flutter 移动端目录：其 build 产物被锁会导致 EBUSY，进而拖垮 Vite dev server
      ignored: ['**/mold_mobile/**', '**/build/**', '**/target/**', '**/node_modules/**'],
    },
  },
  // 使用独立可再生缓存，避开旧 `.vite-temp` 在桌面安全删除钩子下的权限/超时问题
  cacheDir: 'node_modules/.vite-runtime',
  build: {
    // 本机 safe-delete 钩子会拦截 dist 清空操作，禁用自动清空，避免构建失败
    emptyOutDir: false,
    // 桌面本地加载仍保持依赖分包，避免业务主包随表格组件持续膨胀
    chunkSizeWarningLimit: 1200,
    rolldownOptions: {
      output: {
        // 代码分割：将重量级依赖拆为独立 chunk，降低主包体积与首屏加载
        manualChunks(id: string) {
          if (id.includes('node_modules/@element-plus/icons-vue')) {
            return 'element-icons'
          }
          if (id.includes('node_modules/element-plus')) {
            return 'element-plus'
          }
          if (
            id.includes('node_modules/vxe-table') ||
            id.includes('node_modules/vxe-pc-ui') ||
            id.includes('node_modules/@vxe-ui') ||
            id.includes('node_modules/xe-utils') ||
            id.includes('node_modules/dom-zindex')
          ) {
            return 'vxe-table'
          }
          if (id.includes('node_modules/vue') || id.includes('node_modules/vue-router')) {
            return 'vue-vendor'
          }
          // 打印/PDF 相关库拆为独立 chunk，避免膨胀页面主包
          if (
            id.includes('node_modules/jspdf') ||
            id.includes('node_modules/html2canvas') ||
            id.includes('node_modules/dompurify') ||
            id.includes('node_modules/canvg') ||
            id.includes('node_modules/atob') ||
            id.includes('node_modules/fflate')
          ) {
            return 'print-vendor'
          }
        },
      },
    },
  },
})
