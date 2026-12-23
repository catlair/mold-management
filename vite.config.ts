import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'
import { execSync } from 'node:child_process'

const require = createRequire(import.meta.url)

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

// 桌面端版本号（发布单元：桌面端 + 桌面 Web 端）：权威源 = 根 package.json 的 version，
// 由 scripts/sync-version.mjs 派生同步到 src-tauri/* 等定义点。移动端是另一个发布单元，
// 有各自权威源（mobile-web/package.json），号可以不同 —— 版本号走全局单序列，见 docs/launch-and-build.md。
// 注入给 version.ts 兜底显示真实版本，避免硬编码漂移。
const APP_VERSION = JSON.stringify((require('./package.json') as { version: string }).version)

// https://vite.dev/config/
const sharedAlias = { resolve: { alias: { '@mold/shared': fileURLToPath(new URL('./shared/src', import.meta.url)) } } }

// TDesign 的 t-icon 组件默认从 CDN 加载 SVG sprite（https://tdesign.gtimg.com/icon/<ver>/fonts/index.js）：
// 断网 / 页面重载 / WebView 重建后 CDN 拉取失败 → 全站图标（菜单、按钮、标签、提示）一起消失。
// 这里把该 URL 替换成本地 public/tdesign-icon-sprite.js（由 index.html 预先加载）。
const TDESIGN_ICON_CDN_RE = /https:\/\/tdesign\.gtimg\.com\/icon\/[^"']+\/fonts\/index\.js/g
const LOCAL_ICON_SPRITE_URL = '/tdesign-icon-sprite.js'
function tdesignLocalIconSprite() {
  return {
    name: 'tdesign-local-icon-sprite',
    enforce: 'pre' as const,
    transform(code: string) {
      if (!code.includes('tdesign.gtimg.com')) return null
      return { code: code.replace(TDESIGN_ICON_CDN_RE, LOCAL_ICON_SPRITE_URL), map: null }
    },
  }
}

export default defineConfig({
  ...sharedAlias,
  plugins: [vue(), tdesignLocalIconSprite()],
  optimizeDeps: {
    rolldownOptions: {
      plugins: [tdesignLocalIconSprite()],
    },
  },
  define: {
    __BUILD_TIME__: BUILD_TIME,
    __GIT_HASH__: GIT_HASH,
    __APP_VERSION__: APP_VERSION,
  },
  // 强制绑定 IPv4 127.0.0.1：node 26 下 vite 默认解析 localhost 可能只绑 IPv6 [::1]，
  // 而 Tauri WebView2 访问 devUrl(http://localhost:5173) 走 IPv4 会被拒 → 无法加载 HTML。
  server: {
    host: '127.0.0.1',
    port: 5174,
    watch: {
      // 忽略 Flutter 移动端目录：其 build 产物被锁会导致 EBUSY，进而拖垮 Vite dev server
      // target-*：cargo 备用输出目录（.gitignore 同名约定），编译中的 dll 被监视同样会 EBUSY
      ignored: ['**/build/**', '**/target/**', '**/target-*/**', '**/node_modules/**'],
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
