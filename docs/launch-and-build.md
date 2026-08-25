# 启动与构建指南

> 2026-08-22 整理。覆盖场景：**PC 日常运行 / 网页模拟 / 编译验证 / 安装包 / 安卓 APK / 移动 Web 端（PWA）**。
> 密钥相关背景见 `docs/architecture-and-backup.md` 与 `.codebuddy/memory/2026-08-22.md`（Supabase 鉴权迁移）。

---

## 0. 前置条件（一次性）

| 依赖 | 说明 |
|---|---|
| Node.js ≥ 24 | 前端构建（vite 8 / vue-tsc 3） |
| Rust stable | Tauri 后端编译（`cargo --version` 可用） |
| WebView2 | Windows 10/11 一般自带 |
| 项目根 `.dev` 文件 | 编译期密钥注入（**不提交 git**，见下表） |

### `.dev` 环境变量清单（项目根，gitignore 已忽略）

| 变量 | 用途 | 必需 |
|---|---|---|
| `SUPABASE_URL` | 云端项目地址 | 打开云端同步则必需 |
| `SUPABASE_PUBLISHABLE_KEY` | 公开密钥（`sb_publishable_` 开头），配合 Auth 登录走 `authenticated` 角色，受 RLS 约束 | 推荐（内部版本安全模式） |
| `SUPABASE_AUTH_EMAIL` / `SUPABASE_AUTH_PASSWORD` | 桌面端固定账号（GoTrue password grant 登录，凭据只进内存不入 config.json） | 与 publishable key 配套 |
| `SUPABASE_SECRET_KEY` | service key（旁路 RLS）。仅在 publishable 缺失时回退使用 | 兼容保留 |
| `SUPABASE_ACCESS_TOKEN` | Supabase 管理 API token（跑 SQL/策略用，与应用运行无关） | 运维用 |
| `AGENT_ENDPOINT` / `AGENT_MODEL` / `AGENT_API_KEY` | **移动端（Flutter APK）/移动 Web 端（PWA）** 的 AI 助手直连配置（`--dart-define` 注入，桌面端（Tauri）不用它，桌面 Web 端走自己的多 profile 配置） | 移动端 AI 可选 |
| `WEBDAV_URL/USERNAME/PASSWORD/REMOTE_PATH` | 坚果云异地备份（也可在应用设置页配置，存系统 keyring） | 可选 |

> **换 key 后注意**：`build.rs` 已声明 `rerun-if-env-changed`，修改 `.dev` 后重新编译即自动生效（旧构建曾有不生效的坑，已修复）。

---

## 1. 日常运行（开发模式）—— 最常用

```powershell
# 项目根目录
npm run tauri dev
```

一条命令做三件事：起 vite dev server（**127.0.0.1:5174**）→ cargo 编译 debug 版 → 打开「螺丝管理」窗口。

**需要注入云端密钥时**（内部版本开箱即用）：

```bash
# Git Bash：从 .dev 读变量再启动
export SUPABASE_URL=$(grep ^SUPABASE_URL .dev | cut -d= -f2) \
      SUPABASE_PUBLISHABLE_KEY=$(grep ^SUPABASE_PUBLISHABLE_KEY .dev | cut -d= -f2) \
      SUPABASE_AUTH_EMAIL=$(grep ^SUPABASE_AUTH_EMAIL .dev | cut -d= -f2) \
      SUPABASE_AUTH_PASSWORD=$(grep ^SUPABASE_AUTH_PASSWORD .dev | cut -d= -f2)
npm run tauri dev
```

启动成功的标志（控制台）：
```
[Supabase] 使用编译期内置配置（publishable key + Auth 登录）
启动自动同步完成：共 N 行，增量模式 true
```

### ⚠️ debug exe 不能脱离 vite 独立运行

`target\debug\mold-management.exe` 在 debug 构建下加载 **devUrl（localhost:5174）**。直接双击它而 vite 没在跑，窗口会显示**「无法访问页面」**——这是预期行为，不是坏了。想独立运行请用第 3 节的 release/安装包。

### 开发模式的其他入口

- 仅前端（浏览器预览，无 Tauri 后端，走 mock 数据）：`npm run dev`
- 前端类型检查：`npx vue-tsc --noEmit -p tsconfig.app.json`

---

## 1.5 PC 版网页模拟（浏览器预览）

不起 Tauri/Rust，纯浏览器跑 PC 前端，用于**调 UI / 自测样式 / 给人演示**：

```powershell
npm run dev          # vite 起在 http://127.0.0.1:5174
```

原理：`src/api/index.ts` 用 `isTauriEnvironment()`（检测 `__TAURI_INTERNALS__`）判断环境——
浏览器里没有该标记时，数据 API 自动切换到**内置 mock**（每类表生成 `MOCK冲头-*` 等假数据，增删改只改内存）。

**能用的**：页面布局、表格（列配置/偏好/高亮）、主题与色调切换、深色样式调试、打印排版预览。
**不能用的**（依赖 Tauri 后端/系统）：真实数据、AI 助手、Excel 导入导出、附件 PDF 标注、备份/WebDAV/Supabase 设置。

> 注意：此模式改代码热更新秒级生效，调完样式再进第 1 节的完整模式验证数据链路。

---

---

## 2. 编译验证（改动后自检）

```bash
# Rust：编译 + 全量测试（32 个单元测试）
cd src-tauri && cargo check && cargo test

# 云端冒烟测试（真实请求：登录→authenticated 读业务表→next_id RPC）
# 需先 export 上面的 SUPABASE_* 四个变量
cargo test auth_smoke -- --ignored

# 前端类型检查（根目录）
npx vue-tsc --noEmit -p tsconfig.app.json --incremental false
```

### 并行构建 / 端口被占时

- **用户实例正在运行**会锁住 `target\debug\mold-management.exe`（`拒绝访问 os error 5`），用备用输出目录编译：
  `CARGO_TARGET_DIR=target-test npm run tauri dev`（`target-*` 已被 vite watch 忽略和 gitignore）
- vite 端口 5174 被占：先查 `netstat -ano | findstr 5174`，只杀**自己起的** node/vite 进程（杀错会连累正在运行实例的页面供给）。
- vite 报 `EBUSY: watch`：通常是监视到了 cargo 输出目录，确认 `vite.config.ts` watch.ignored 含 `**/target-*/**`。

---

## 3. 用户安装包（免 Node、双击即用）

安装包是 **release 构建**：前端 dist 被内嵌进 exe，不依赖 vite/devUrl，也内置云端密钥。

```powershell
# 项目根目录（脚本会自动读 .dev 注入密钥）
powershell -ExecutionPolicy Bypass -File build_desktop.ps1
```

等价于 `npm run build:app` = `npm run build`（先出 dist）+ `tauri build`（release 编译 + 打包）。

### 产物位置

| 平台 | 路径 |
|---|---|
| Windows 安装包 | `src-tauri\target\release\bundle\nsis\螺丝管理_0.1.8_x64-setup.exe` |
| Windows 绿色 exe | `src-tauri\target\release\mold-management.exe`（同样内嵌页面，可独立运行） |
| Windows 签名文件 | `…_setup.exe.sig`（`createUpdaterArtifacts` 开启后由 `tauri build` 自动生成，供自动更新验签） |
| macOS | `src-tauri\target\release\bundle\dmg\…dmg`（targets 含 dmg，需在 mac 上构建） |

### 发版前清单

1. 版本号三处同步：`src-tauri/tauri.conf.json` 的 `version`、`CHANGELOG.md`、移动端（`mold_mobile`，桌面端与移动端统一版本）。
2. `build_desktop.ps1` 现注入 5 个 SUPABASE 变量（publishable 优先、secret 兼容回退），确认 `.dev` 值为最新。
3. 跑一遍第 2 节的编译验证 + 冒烟测试。
4. 装出来的包首次启动：自动写内置 Supabase 配置并替换 config.json 里可能残留的旧 service key（日志 `[Supabase] 使用编译期内置配置`）。
5. **发布自动更新**（可选，但发版应做）：`powershell -ExecutionPolicy Bypass -File scripts\publish-update.ps1 -Notes "更新说明"`——自动生成 `update.json`/`mobile.json` 并把安装包+签名+清单+APK 上传到 Supabase Storage（公开 bucket `mold-updates`），经 `cy.thefish.icu/updates/` 反向代理 + CF 边缘缓存加速。传 `-ApkPath` 可指定移动端（Flutter APK）路径。

> **自动更新签名**：`src-tauri/updater.key`（Tauri signer 私钥）本地生成、已 gitignore，`build_desktop.ps1` 会自动注入 `TAURI_SIGNING_PRIVATE_KEY` 使安装包带签名。**该私钥一旦泄露需重新生成密钥对并更新所有客户端公钥**。更新源故障时不影响应用正常使用（启动检测静默失败）。

### 自动更新机制速览

- 桌面端：启动后静默 GET `https://cy.thefish.icu/updates/update.json`（CF 反代 Supabase），发现新版本首次弹大对话框（含更新说明），「稍后」后同版本仅显示顶部小提示条；「设置 → 软件更新」可手动检查。
- 移动端（Flutter APK）：「更多 → 关于 → 检查更新」拉 `mobile.json` 比对版本，有新版弹窗引导跳转浏览器下载。
- PWA：靠 Service Worker 缓存破冰自动更新，无额外开发。

---

## 4. 安卓版（Flutter APK，`mold_mobile/`）

移动端（Flutter）是独立 Flutter 工程（当前 `pubspec.yaml` 版本 0.1.9+4），与桌面端（Tauri）共用 Supabase 真源，表名/序列映射在 `lib/services/supabase_client.dart`（改动需与 `supabase.rs`、`schema.sql` 三处同步，详见 architecture-and-backup.md §2.1）。

### 开发调试

```powershell
cd mold_mobile
flutter run                     # 需要已连接的真机或 Android 模拟器（flutter devices 查看）
```

云端配置开发期同样用 `--dart-define` 注入，参数与 `build_apk.ps1` 一致（URL / SUPABASE_KEY / APP_VERSION / AGENT_*）。

### 打 APK 包

```powershell
cd mold_mobile
powershell -ExecutionPolicy Bypass -File build_apk.ps1            # 默认 arm64（主流安卓机）
powershell -ExecutionPolicy Bypass -File build_apk.ps1 -Target fat  # 含多架构的胖包
```

脚本自动从根目录 `.dev` 注入：`SUPABASE_URL` + `SUPABASE_SECRET_KEY`（移动端目前仍是 secret key 模式，
迁移 authenticated 方案在遗留清单里），可选注入 `AGENT_ENDPOINT/MODEL/API_KEY`，并附加 `APP_VERSION=<版本>-<git短哈希>`。

- 产物：`mold_mobile/build/app/outputs/flutter-apk/app-release.apk`
- 发布惯例：复制为 `dist-apk/mold-management-arm64.apk`，用 `gh release create vX.Y.Z dist-apk/mold-management-arm64.apk` 发 GitHub Release（见 architecture-and-backup.md）
- 注意脚本里 Flutter SDK 路径写死为 `C:\Users\Administrator\flutter-sdk3`，换机器要改

---

## 5. 移动 Web 端（Flutter PWA + Cloudflare Workers）

PWA 与安卓同源（`mold_mobile`），构建为 Flutter Web 后由 Cloudflare Worker 托管，访问地址 **https://cy.thefish.icu**。
鉴权模型与 PC 新模式一致：**publishable key + Supabase Auth 固定账号登录**（`authenticated` 角色，受 RLS 约束，
策略见 `supabase/rls_security.sql`）。

### 构建 + 部署

```powershell
cd mold_mobile
powershell -ExecutionPolicy Bypass -File build_pwa.ps1 -Release   # 产物 mold_mobile/build/web
npx wrangler deploy                                               # 发布主站 worker → cy.thefish.icu
```

`build_pwa.ps1` 做的事（都有注释，改前先读）：
1. 从 `.dev` 注入 `SUPABASE_URL` + `SUPABASE_PUBLISHABLE_KEY`（anon key，即使进 JS bundle 也无超级权限）+ `APP_VERSION`；
2. 离线补丁：复制 Flutter SDK 的 CanvasKit 到本地并改 `flutter_bootstrap.js` 用本地路径（内网白屏修复）；
3. 缓存破冰：入口 JS 加 `?v=<时间戳>`，并把同值写入 `worker.js` 的 `CACHE_BUST`（旧缓存用户 302 强制拉新）；
4. 清理 `.br/.gz` 预压缩变体（CF Automatic Compression 会剥 Content-Encoding，自行协商反而白屏——别恢复，除非关掉 zone 压缩）。

### 本地调试 / 其他 worker

- 本地起 PWA：`cd mold_mobile && npx wrangler dev`（历史日志见 wrangler-dev*.log）
- AI 助手代理 worker：`mold_mobile/cf/llm_proxy/`（`mold-llm-proxy`，独立 `wrangler deploy`），PWA 的 AGENT_ENDPOINT 可指向它
- 主站配置：`mold_mobile/wrangler.toml`（静态资源指向 `./build/web`，SPA 回退，自定义域 cy.thefish.icu）

### PWA 改动后的自检顺序

1. `build_pwa.ps1 -Release` 重新构建（注意 canvasKit/缓存补丁是否正常打上）；
2. `wrangler deploy` 后用无痕窗口打开 cy.thefish.icu（避开旧 Service Worker 缓存）；
3. 登录 → 各业务表有数据 → 「关于」页构建指纹（版本+git 哈希）为最新。

## 5.5 桌面 Web 端 版（Vue + Cloudflare Pages）

桌面 Web 端 Vue 应用（`src/`）可构建为生产桌面 Web 端，浏览器直连 Supabase 云端真源（非 mock），与桌面端（Tauri）共用同一套前端代码与业务逻辑：

- **数据层**：浏览器分支经 `src/api/web/` 用 supabase-js 直连（登录/CRUD/附件/Excel/AI SSE），核心库存计算走 Rust WASM（`core/` 库，失败回退 TS）。
- **访问地址**：**https://cyweb.thefish.icu**（独立域名，由 Cloudflare Pages 静态托管，不经 Workers 逻辑）。
- **与移动 Web 端（PWA，cy.thefish.icu）区别**：移动 Web 端（PWA）是 Flutter 移动端 Web 版；桌面 Web 端（cyweb.thefish.icu）是桌面端 Vue 桌面版同款界面。

### 构建 + 部署

```powershell
# 项目根目录
powershell -ExecutionPolicy Bypass -File scripts\deploy-web.ps1   # 构建 dist + 部署到 Pages
```

首次使用需在 CF Dashboard：
1. 创建 Pages 项目 `mold-pc-web`；
2. Pages 项目 → Settings → Custom domains 添加 **cyweb.thefish.icu**（CF 自动加 DNS + SSL，绑定后立即生效）；
3. 之后每次发布只需重跑 `deploy-web.ps1`。

### 本地调试 / 构建

- 本地起桌面 Web 端：`npm run dev:web`（`--mode web` 注入 `.env.web` 的 Supabase URL + publishable key）；
- 仅构建不部署：`npm run build:web`（产物 `dist/`）；
- 云端配置来源：根目录 `.env.web`（只含 `VITE_SUPABASE_URL` + `VITE_SUPABASE_PUBLISHABLE_KEY`，**不含账号密码/secret**，gitignore 已忽略）。

### 桌面 Web 端 改动后的自检顺序

1. `npm run build:web` 类型检查 + 构建通过；
2. `npm run dev:web` 本地浏览器验证登录页、业务页数据、库存（WASM）、AI 对话、附件、Excel 导出；
3. `scripts\deploy-web.ps1` 部署后无痕窗口打开 cyweb.thefish.icu 冒烟。

## 6. 常见问题速查

| 症状 | 原因 | 处理 |
|---|---|---|
| 双击 debug exe「无法访问页面」 | debug 构建加载 devUrl，vite 没跑 | 用 `npm run tauri dev`，或打 release 包 |
| `failed to remove … mold-management.exe (os error 5)` | 已有实例占用 | 用 `CARGO_TARGET_DIR` 备用目录，或关掉实例 |
| 换了 `.dev` key 但行为没变 | 旧构建缓存 | 正常情况 build.rs 会自动重编；若没触发，`cargo clean -p mold-management` 后重编 |
| 启动后云端拉取为 0 行 | 增量水位已最新 | 正常；要看全量可看日志「增量模式」标记 |
| 端口 5174 占用 | 残留 vite | 找到 PID 后确认是本项目的 node 再杀 |
| PWA 更新后还是旧版 | Service Worker 缓存 | 无痕窗口验证；确认 build_pwa.ps1 的时间戳补丁已打 |
| APK/PWA 打开后云端无数据 | `.dev` 缺对应 key / 登录失败 | 检查构建日志注入行；PWA 确认用的是 publishable key |
