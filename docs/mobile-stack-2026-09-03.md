# 移动端技术栈与发布（2026-09-03 起）

> 本文是移动端**现行权威文档**。历史文档（plan-0.2.2 / pwa-feasibility / code-review-2026-08-24 等）
> 描述的 **Flutter 移动端（APK/PWA）已于 2026-09-03 退役**：源码自 `mold_mobile/` 移除，
> 由下列两个工程取代（与旧 Flutter 端共用同一 Supabase 真源）。

## 现行移动端组成

| 端 | 工程 | 技术 | 访问/产物 |
|---|---|---|---|
| 移动 Web 端 | `mobile-web/` | Vue 3 + TDesign，`vite --mode web` | PWA @ https://cy.thefish.icu（离线 IndexedDB + Service Worker） |
| 移动 App（Android） | `mobile-web/src-tauri/` | Tauri 2（Rust + Android WebView），前端同 `mobile-web`（`--mode tauri`） | APK：`cy.thefish.icu/updates/mold-management-tauri-arm64-<v>.apk` |
| 边缘 Worker | `mobile-web/worker/` | Cloudflare Worker `cymy-lsgl` | 承载 cy.thefish.icu（见下） |

> 说明：Worker 部署文件统一放在 `mobile-web/worker/`（与前端、Tauri 壳同在一个 mobile-web 工程内，无独立移动目录）。
> 部署内容：`worker.js`（主 Worker）、`wrangler.toml`（name=cymy-lsgl，静态资源绑定 `../dist`）、`cf/`（附属代理）。
> `cy.thefish.icu` 由该 Worker 提供：`/api/supabase/*` 反代、`/updates/*` 更新文件、`/att/*` 附件鉴权读取、静态资源+SPA。

## 统一云端链路（重要）

国内直连 `*.supabase.co` 不稳定，**移动端一律走 CF 代理**：

- 构建时 `VITE_SUPABASE_URL = https://cy.thefish.icu/api/supabase`
- 网页版同源（cy.thefish.icu）无 CORS；Tauri 壳 origin（`http://tauri.localhost`）跨域由 Worker 放行
- 代理预检必须允许：`authorization, apikey, x-client-info, content-type, range, range-unit, prefer, accept, accept-profile, x-supabase-api-version`（缺 `range-unit` 会导致分页同步在壳内全量 `Failed to fetch`，2026-09-03 事故）
- `.env.web` 与 `.env.tauri` 都指向代理地址；`mobile-web/.env.web` 不入 git

## 构建

前置：Node ≥ 24；Android APK 另需 JDK 17（JAVA_HOME）、Android SDK/NDK、Rust android target（aarch64 等）。
`.env.web` 需配置 `VITE_SUPABASE_URL` / `VITE_SUPABASE_PUBLISHABLE_KEY`（模板 `mobile-web/.env.web.example`）。

```powershell
# 1) 移动 Web（PWA）构建
cd mobile-web
npm run build            # vite --mode web（读 .env.web）

# 2) App 前端（tauri 模式，同样读 .env.web）
npm run build:tauri      # vite --mode tauri

# 3) Android 签名 APK（arm64）
powershell -ExecutionPolicy Bypass -File scripts/build-mobile-tauri.ps1
# 产物：mobile-web/src-tauri/gen/android/app/build/outputs/apk/universal/release/app-universal-release.apk
```

## 发布

### Web PWA + Worker（cy.thefish.icu）

```powershell
# 构建前端（mobile-web，mode web）→ 在 mobile-web/worker 执行 wrangler deploy
powershell -ExecutionPolicy Bypass -File scripts/deploy-mobile-web.ps1
```

### App 前端热更（OTA，壳不变，冷启动生效）

```powershell
# 版本须严格大于已发布 bundle；依赖 hot-update-sign + minisign 私钥（本地，不入库）
powershell -ExecutionPolicy Bypass -File scripts/publish-hot-update.ps1 -Version 0.2.15
```

### App 完整版（APK + 版本清单）

```powershell
# APK 已构建时直接上传并更新 tauri-mobile.json（App 内「检查更新」据此提示下载）
powershell -ExecutionPolicy Bypass -File scripts/publish-mobile-tauri.ps1 -Notes "更新说明"
```

版本号走**全局单序列**（2026-09-17 定稿）：移动端的权威源是 `mobile-web/package.json` 的 `version`，
其派生点（`mobile-web/src-tauri/tauri.conf.json`、`.../Cargo.toml`、`.../Cargo.lock`、
Android `tauri.properties`）由 `npm run version:sync` 写入，漂移校验 `npm run version:check:mobile`。
**发布移动端时先 `npm run version:bump:mobile`** —— 取「全局最新（各端最大值）+ 1」，桌面端没发布就保持原号；
`publish-mobile-tauri.ps1` 会硬校验「本端持有全局最新号」，不通过直接退出。详见
`docs/launch-and-build.md` 的「发版前清单」。
APK 壳内嵌版本即 APK 版本；OTA 热更 bundle 版本须**严格大于壳版本**（水位线机制），
故不参与本序列，由 `publish-hot-update.ps1 -Version` 单独指定。

## 更新渠道（App 内）

- 「我的 → 检查更新」：先查 OTA bundle（tauri-hot-update/manifest.json），无更新再查完整版
  （tauri-mobile.json），发现更高版本弹窗给 APK 下载链接（拉起系统浏览器）。
- 启动后 8 秒静默 OTA 下载，staged 后**需完全退出再打开**生效。

## 排障

- 同步/登录失败弹窗可一键复制；同时自动上报 `app_diagnostics` 表（匿名写、服务端读），后台直接可查：
  `select version, origin, category, message from public.app_diagnostics order by id desc limit 20;`
- 无 `id` 主键表（`punch_stock` 等库存汇总）必须登记在 `mobile-web/src/api/sync.ts` 的 `IDLESS_SORT_COL`。
- 壳内新包不生效：卸载重装（清 WebView 缓存）或确认 About 版本与 OTA manifest 一致。

## 密钥（不入库）

- `mobile-web/src-tauri/android-signing.properties`、`mold-mobile.keystore`（APK 签名）
- `mobile-web/src-tauri/hot-update.key(.minisign)`、`hot-update.properties`（OTA 签名）
- 以上仅存在于构建机本地（src-tauri/.gitignore），克隆后发布需自行放回。
