/// <reference types="vite/client" />

declare const __BUILD_TIME__: string
declare const __GIT_HASH__: string
/** 应用版本号：构建期由 vite.config.ts 从 package.json 注入（More 页展示/检查更新）。 */
declare const __APP_VERSION__: string
/** SW 注册 URL 构建号：每次构建变化，用于 /sw.js?v=<build> 绕开边缘缓存。 */
declare const __SW_BUILD__: string
