import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import { createRequire } from 'node:module'
import { VitePWA } from 'vite-plugin-pwa'
import { viteStaticCopy } from 'vite-plugin-static-copy'

// vite-plugin-wasm 是 CJS 包，verbatimModuleSyntax 下用 require 加载避免默认导入类型互操作问题。
// 与 PC 端 src/vite.config.ts 保持同一姿势（规避方式已验证）。
const require = createRequire(import.meta.url)
const wasmPlugin = require('vite-plugin-wasm') as unknown as () => unknown

// https://vite.dev/config/
export default defineConfig({
  // vite-plugin-wasm：加载 Rust 核心计算库（core/pkg 的 wasm-bindgen 产物），库存计算等。
  plugins: [
    vue(),
    wasmPlugin() as any,
    // pdf.js 的 CJK 字符映射表与标准字体（中文 PDF 正常渲染需要），供 PdfPreview 的 cMapUrl 引用
    viteStaticCopy({
      targets: [
        { src: 'node_modules/pdfjs-dist/cmaps/**', dest: 'pdfjs/cmaps', rename: { stripBase: true } },
        { src: 'node_modules/pdfjs-dist/standard_fonts/**', dest: 'pdfjs/standard_fonts', rename: { stripBase: true } },
      ],
    }),
    // PWA：Service Worker 预缓存全部构建产物（含 wasm），断网可打开（本地 IndexedDB 数据 + 离线写入补推）。
    VitePWA({
      registerType: 'autoUpdate',
      injectRegister: 'script-defer',
      includeAssets: ['favicon.png', 'favicon.svg', 'icons/Icon-192.png', 'icons/Icon-512.png'],
      manifest: false, // manifest.webmanifest 在 public/ 自管（复用 Flutter PWA 图标）
      workbox: {
        // 预缓存范围：哈希产物 + 图标字体等静态资源；mjs 是 pdf.js 的 worker 脚本（离线 PDF），
        // webmanifest 是 PWA 清单（离线冷启动安装/图标需要）
        globPatterns: ['**/*.{js,mjs,css,html,ico,svg,png,woff2,wasm,webmanifest}'],
        // SPA 回退：导航请求离线时回 index.html；/updates/* 更新清单不参与（必须走网络）
        navigateFallback: 'index.html',
        navigateFallbackDenylist: [/^\/updates\//],
        cleanupOutdatedCaches: true,
      },
    }),
  ],
  server: {
    // 移动端 Web 独立端口，与 PC dev(5174) 区分；强制 IPv4 避免 node 高版本只绑 IPv6
    host: '127.0.0.1',
    port: 5175,
    // 允许访问仓库根（core/pkg 的 wasm 产物与数据层相对引用位于项目根）
    fs: { allow: ['..'] },
    watch: {
      // 忽略其他项目的目录（Flutter 产物 / Rust target 等）；注意不能忽略本应用 src/，
      // 否则开发时改代码不会触发 HMR / 热更新。
      ignored: ['**/mold_mobile/**', '**/pc-web/**', '**/build/**', '**/target/**', '**/target-*/**', '**/node_modules/**', '**/dist/**'],
    },
  },
  cacheDir: 'node_modules/.vite-runtime',
  build: {
    emptyOutDir: true,
    chunkSizeWarningLimit: 1200,
    rolldownOptions: {
      output: {
        manualChunks(id: string) {
          if (id.includes('node_modules/vue') || id.includes('node_modules/vue-router')) {
            return 'vue-vendor'
          }
        },
      },
    },
  },
})
