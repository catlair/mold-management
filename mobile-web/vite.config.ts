import { defineConfig, loadEnv } from 'vite'
import vue from '@vitejs/plugin-vue'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'
import { VitePWA } from 'vite-plugin-pwa'
import { viteStaticCopy } from 'vite-plugin-static-copy'

import { cloudflare } from "@cloudflare/vite-plugin";

// vite-plugin-wasm 是 CJS 包，verbatimModuleSyntax 下用 require 加载避免默认导入类型互操作问题。
// 与 PC 端 src/vite.config.ts 保持同一姿势（规避方式已验证）。
const require = createRequire(import.meta.url)
const wasmPlugin = require('vite-plugin-wasm') as unknown as () => unknown
// 移动端版本号（发布单元：移动 App + 移动 Web 端）：权威源 = 本工程 package.json，
// 由 scripts/sync-version.mjs 派生同步到 src-tauri/* 等定义点。
// 注：与桌面端是不同的发布单元，号可以不同；版本号走全局单序列（发布端取「全局最新 + 1」）。
const pkg = require('./package.json') as { version: string }

// https://vite.dev/config/
export default defineConfig(({ mode, command }) => {
  // Tauri 移动壳构建（npm run build:tauri → vite build --mode tauri）：
  // 产物由 Tauri 打进二进制（tauri:// 自定义协议自带缓存），Service Worker 无意义
  // 且在自定义协议下注册会异常，故禁用 PWA 插件；Web PWA 模式（--mode web）不受影响。
  const isTauri = mode === 'tauri'
  // 是否构建阶段（vite build）——cloudflare 插件仅在 dev 启用，见 plugins 说明。
  const isBuild = command === 'build'
  // Tauri 模式复用 .env.web 的云端配置（Supabase URL/key 等）：不建 .env.tauri 双份文件，
  // 通过 define 静态替换 import.meta.env.VITE_*，与 --mode web 的 env 注入语义一致。
  const webEnv = isTauri ? loadEnv('web', process.cwd(), 'VITE_') : {}
  return {
    define: {
      __APP_VERSION__: JSON.stringify(pkg.version),
      'import.meta.env.VITE_APP_VERSION': JSON.stringify(pkg.version),
      // SW 注册 URL 构建号：每次构建变化 → /sw.js?v=<build> 的边缘缓存键必 MISS（绕开 CF 边缘旧副本）
      __SW_BUILD__: JSON.stringify(Date.now().toString(36)),
      ...Object.fromEntries(
        Object.entries(webEnv).map(([k, v]) => [`import.meta.env.${k}`, JSON.stringify(v)]),
      ),
    },
    // 共享层数据与逻辑（@mold/shared → 仓库根 shared/src）：解析到源码（file: 符号链接 + alias 双保险）
    resolve: {
      alias: {
        '@mold/shared': fileURLToPath(new URL('../shared/src', import.meta.url)),
      },
    },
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
      ...(isTauri
        ? []
        : [
            VitePWA({
              registerType: 'autoUpdate',
              // 注册改由 main.ts 手工完成（/sw.js?v=<构建号>，绕开 CF 边缘对 /sw.js 的旧副本缓存）；
              // injectRegister=null 不再注入 registerSW.js。
              injectRegister: null,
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
          ]),
      // cloudflare 插件只在 dev（vite serve）启用：dev 时它把 Worker 路由跑在本地 wrangler 环境里。
      // build 阶段必须禁用——本机实测 `npm run build` / `npm run build:tauri`（经 npm 转发 stdio）
      // 会卡死在「✓ 7744 modules transformed.」之后不再前进（进程 CPU 零增长、无 cargo 进程），
      // 而同一条 vite 命令直调（node_modules/.bin/vite build --mode tauri）11s 正常完成；
      // PC 端构建无此插件，从未出现该现象，故判定为该插件与 npm 包装/代理环境的交互挂起。
      // 部署链路不依赖它：Worker 配置走 worker/wrangler.toml 的 assets.directory=../dist。
      ...(isBuild ? [] : [cloudflare()])
    ],
    server: {
      // 移动端 Web 独立端口，与 PC dev(5174) 区分；强制 IPv4 避免 node 高版本只绑 IPv6
      host: '127.0.0.1',
      port: 5175,
      // 允许访问仓库根（core/pkg 的 wasm 产物与数据层相对引用位于项目根）
      fs: { allow: ['..'] },
      watch: {
        // 忽略其他项目的目录（Flutter 产物 / Rust target 等）；注意不能忽略本应用 src/，
        // 否则开发时改代码不会触发 HMR / 热更新。src-tauri 变更经 tauri dev 自行重建。
        ignored: ['**/pc-web/**', '**/build/**', '**/target/**', '**/target-*/**', '**/node_modules/**', '**/dist/**'],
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
  };
})