# 启动与构建指南

> 2026-08-22 整理，2026-09-03 更新移动端章节。覆盖场景：**PC 日常运行 / 网页模拟 / 编译验证 / 安装包 / 移动 App（Android）/ 移动 Web 端（PWA）**。
> 密钥相关背景见 `docs/architecture-and-backup.md` 与 `.codebuddy/memory/2026-08-22.md`（Supabase 鉴权迁移）。
>
> ⚠️ **Flutter 移动端（APK/PWA）已退役（2026-09-03）**。下文「安卓 APK」指
> `mobile-web/src-tauri`（Tauri 壳），「移动 Web/PWA」指 `mobile-web`（Vue3）。移动端现行权威说明见
> **`docs/mobile-stack-2026-09-03.md`**。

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
| `AGENT_ENDPOINT` / `AGENT_MODEL` / `AGENT_API_KEY` | **遗留**：Flutter 移动端已退役，不再经 `--dart-define` 注入；桌面 Web/移动端 AI 助手走各自配置 | 不再必需 |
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

1. **版本号（全局单序列 + 分端分发）**：

   四端架构，但发布单元是**两个**：桌面端（桌面端 exe/安装包 + 桌面 Web 端，共用一份 `src/` 前端）
   与移动端（移动 App APK + 移动 Web 端，共用一份 `mobile-web/` 前端）。

   | 发布单元 | 覆盖 | 权威源（唯一可读处） | 派生定义点 |
   | --- | --- | --- | --- |
   | 桌面端 | 桌面端 + 桌面 Web 端（pc.cy.thefish.icu） | 根 `package.json` | `src-tauri/tauri.conf.json`、`src-tauri/Cargo.toml`、`src-tauri/Cargo.lock`、`src/utils/version.ts` |
   | 移动端 | 移动 App + 移动 Web 端（cy.thefish.icu） | `mobile-web/package.json` | `mobile-web/src-tauri/tauri.conf.json`、`.../Cargo.toml`、`.../Cargo.lock`、`.../gen/android/app/tauri.properties` |

   ```powershell
   npm run version:bump               # 发布桌面端：取「全局最新 + 1」（默认只动桌面端）
   npm run version:bump:mobile        # 发布移动端：取「全局最新 + 1」（桌面端保持原号）
   npm run version:bump:all           # 两端同时发布：共用同一个新号
   npm run version:sync               # 按各端权威源重写其派生点（幂等，不改号）
   npm run version:check              # 校验各端组内自洽（:desktop / :mobile 可只查一端）
   npm run verify:version             # 离线验证序列规则（临时目录跑真实脚本，70 项断言）
   ```

   **规则（2026-09-17 定稿）**：
   - 版本号来自**同一个全局递增序列**；发布某端 = 该端取「全局最新 + 1」。
     例：桌面 0.3.99 / 移动 0.3.98 → 发布移动端 → 移动 **0.3.100**，桌面仍 0.3.99；
     随后发布桌面端 → 桌面 **0.3.101**，移动仍 0.3.100。两端同时发布则都取 0.3.100。
   - **没参与本次发布的端保持原号**，各端号不同是正常的（不存在「漂移」一说）；
     只有**某一端内部各定义点不一致**才是漂移，`--check` 查的就是这个。
   - 号只在发布时前进：不因为「另一端号更小」去补号，也不因此重新打包。
   - 「全局最新」= 各端版本号的最大值。`publish-update.ps1` / `publish-mobile-tauri.ps1` 会
     硬校验**本次要发布的那一端正好持有全局最新号**，否则先 `version:bump` 再发（防撞号）。

   派生点**禁止手工编辑**（改了会被下次同步覆盖 / 校验报错）；Android
   `versionCode = minor*1000 + patch`（0.3.100 → 3100）。

   - `build:app` / `build:web` 前置校验 **desktop 端**（`npm run version:check:desktop`）；
     `mobile-web` 的 `build` / `build:tauri` 前置校验 **mobile 端**。
   - 桌面 Web 端（pc.cy.thefish.icu）与移动 Web 端（cy.thefish.icu）的界面版本号分别来自
     构建期注入的 `__APP_VERSION__`（根 package.json）与 `mobile-web/package.json`，随同步自动生效。
   - **热更 bundle 版本不参与本序列**：`tauri-plugin-hot-update` 要求 bundle 版本**严格大于壳版本**，
     故热更号必然高于所属端版本号，由 `publish-pc-hot-update.ps1` / `publish-hot-update.ps1` 单独指定。
   - 另需同步 `CHANGELOG.md`。
2. `build_desktop.ps1` 现注入 5 个 SUPABASE 变量（publishable 优先、secret 兼容回退），确认 `.dev` 值为最新。
3. 跑一遍第 2 节的编译验证 + 冒烟测试。
4. 装出来的包首次启动：自动写内置 Supabase 配置并替换 config.json 里可能残留的旧 service key（日志 `[Supabase] 使用编译期内置配置`）。
5. **发布自动更新**（可选，但发版应做）：`powershell -ExecutionPolicy Bypass -File scripts\publish-update.ps1 -Notes "更新说明"`——自动生成 `update.json`/`mobile.json` 并把安装包+签名+清单+APK 上传到 Supabase Storage（公开 bucket `mold-updates`），经 `cy.thefish.icu/updates/` 反向代理 + CF 边缘缓存加速。移动端（Tauri APK）发布走
`scripts/publish-mobile-tauri.ps1`，前端热更走 `scripts/publish-hot-update.ps1`。

> **自动更新签名**：`src-tauri/updater.key`（Tauri signer 私钥）本地生成、已 gitignore，`build_desktop.ps1` 会自动注入 `TAURI_SIGNING_PRIVATE_KEY` 使安装包带签名。**该私钥一旦泄露需重新生成密钥对并更新所有客户端公钥**。更新源故障时不影响应用正常使用（启动检测静默失败）。

### 自动更新机制速览

- 桌面端：启动后静默 GET `https://cy.thefish.icu/updates/update.json`（CF 反代 Supabase），发现新版本首次弹大对话框（含更新说明），「稍后」后同版本仅显示顶部小提示条；「设置 → 软件更新」可手动检查。
- 移动 App（Tauri，Android）：启动静默 OTA（tauri-hot-update），或「我的 → 检查更新」查 OTA 与完整版
  （tauri-mobile.json，`https://cy.thefish.icu/updates/tauri-mobile.json`），发现更高 APK 弹窗给下载链接。
- 移动 Web PWA（Vue）：Service Worker autoUpdate 自动更新，无额外开发。

---

## 4. 安卓 App（Tauri，`mobile-web/src-tauri/`）

移动 App 前端与移动 Web 同一工程（`mobile-web/`），Android 壳由 `mobile-web/src-tauri/`（Tauri 2）承载，
前端以 `--mode tauri` 构建（读 `mobile-web/.env.web`，注入 CF 代理地址 `cy.thefish.icu/api/supabase`）后内嵌进壳。
表名/序列映射见 `mobile-web/src/api/`（`webTableEn`/`TABLE_ID_SEQ`），改动需与 `supabase/schema.sql`、桌面端
`supabase.rs` 口径同步（详见 docs/mobile-stack-2026-09-03.md）。

### 开发调试

```powershell
cd mobile-web
npm run dev          # 仅前端（vite --mode web，127.0.0.1:5175）
npm run tauri:dev    # tauri dev（壳内预览窗口调试）
```

### 打 APK（签名）

```powershell
powershell -ExecutionPolicy Bypass -File scripts/build-mobile-tauri.ps1            # 默认 arm64
powershell -ExecutionPolicy Bypass -File scripts/build-mobile-tauri.ps1 -Target aarch64
```

- 前置：JDK 17、Android SDK/NDK、Rust android target（见 docs/mobile-stack-2026-09-03.md）
- 签名：`mobile-web/src-tauri/android-signing.properties` + `mold-mobile.keystore`（本地持有，不入库）
- 产物：`mobile-web/src-tauri/gen/android/app/build/outputs/apk/universal/release/app-universal-release.apk`

### 发布

```powershell
# 上传 APK + 更新 tauri-mobile.json（App 内「检查更新」据此给下载链接）
powershell -ExecutionPolicy Bypass -File scripts/publish-mobile-tauri.ps1 -Notes "更新说明"
# 前端热更（壳不变，冷启动生效）：版本须严格递增
powershell -ExecutionPolicy Bypass -File scripts/publish-hot-update.ps1 -Version 0.2.15
```

---

## 5. 移动 Web 端（Vue PWA + Cloudflare Workers）

移动 Web 端是 `mobile-web/`（Vue3 + TDesign），构建后由 Cloudflare Worker（`mobile-web/worker/`，name=cymy-lsgl）托管，
静态资源绑定 `mobile-web/dist`（wrangler.toml 的 `../dist`），访问地址 **https://cy.thefish.icu**。
鉴权：publishable key + Supabase Auth 登录（`authenticated` 角色，受 RLS 约束，策略见 `supabase/rls_security.sql`）。
云端请求统一走同源反代 `/api/supabase/*`（不直连 supabase.co）。

### 构建 + 部署

```powershell
powershell -ExecutionPolicy Bypass -File scripts/deploy-mobile-web.ps1   # 构建(--mode web) + wrangler deploy
```

单独构建 / 本地调试：

```powershell
cd mobile-web
npm run dev          # vite --mode web（127.0.0.1:5175）
npm run build        # 产物 mobile-web/dist
```

- 缓存：Vite 带哈希资源 immutable 长缓存；index.html no-cache；Service Worker（PWA）autoUpdate 自动更新。
- Worker 职责（`mobile-web/worker/worker.js`）：`/updates/*` 更新文件反代、`/api/supabase/*` Supabase API 反代、
  `/att/*` 附件鉴权读取、静态资源 + SPA 回退（历史 Flutter PWA 破冰逻辑已随退役移除）。

### PWA 改动后的自检顺序

1. `scripts/deploy-mobile-web.ps1` 构建并发布；
2. 无痕窗口打开 cy.thefish.icu（避开旧 Service Worker 缓存）；
3. 登录 → 各业务表有数据 → 「我的 → 关于」版本号为最新。

## 5.5 桌面 Web 端 版（Vue + Cloudflare Pages）

桌面 Web 端 Vue 应用（`src/`）可构建为生产桌面 Web 端，浏览器直连 Supabase 云端真源（非 mock），与桌面端（Tauri）共用同一套前端代码与业务逻辑：

- **数据层**：浏览器分支经 `src/api/web/` 用 supabase-js 直连（登录/CRUD/附件/Excel/AI SSE），核心库存计算走 Rust WASM（`core/` 库，失败回退 TS）。
- **访问地址**：**https://pc.cy.thefish.icu**（主链接；备用 https://cyweb.thefish.icu——同一 Pages 项目 mold-pc-web 的两个自定义域名，静态托管，不经 Workers 逻辑）。
- **与移动 Web 端（cy.thefish.icu）区别**：移动 Web 端是 `mobile-web/`（Vue3）移动版 PWA；桌面 Web 端（pc.cy.thefish.icu）是桌面端 Vue 桌面版同款界面（同一 `src/`，不同构建/域名/数据入口）。

### 构建 + 部署

```powershell
# 项目根目录
powershell -ExecutionPolicy Bypass -File scripts\deploy-web.ps1   # 构建 dist + 部署到 Pages
```

首次使用需在 CF Dashboard：
1. 创建 Pages 项目 `mold-pc-web`；
2. Pages 项目 → Settings → Custom domains 添加 **pc.cy.thefish.icu**（主）与 **cyweb.thefish.icu**（备用）（CF 自动加 DNS + SSL，绑定后立即生效）；
3. 之后每次发布只需重跑 `deploy-web.ps1`。

### 本地调试 / 构建

- 本地起桌面 Web 端：`npm run dev:web`（`--mode web` 注入 `.env.web` 的 Supabase URL + publishable key）；
- 仅构建不部署：`npm run build:web`（产物 `dist/`）；
- 云端配置来源：根目录 `.env.web`（只含 `VITE_SUPABASE_URL` + `VITE_SUPABASE_PUBLISHABLE_KEY`，**不含账号密码/secret**，gitignore 已忽略）。

### 桌面 Web 端 改动后的自检顺序

1. `npm run build:web` 类型检查 + 构建通过；
2. `npm run dev:web` 本地浏览器验证登录页、业务页数据、库存（WASM）、AI 对话、附件、Excel 导出；
3. `scripts\deploy-web.ps1` 部署后无痕窗口打开 pc.cy.thefish.icu 冒烟。

## 6. 常见问题速查

| 症状 | 原因 | 处理 |
|---|---|---|
| 双击 debug exe「无法访问页面」 | debug 构建加载 devUrl，vite 没跑 | 用 `npm run tauri dev`，或打 release 包 |
| `failed to remove … mold-management.exe (os error 5)` | 已有实例占用 | 用 `CARGO_TARGET_DIR` 备用目录，或关掉实例 |
| 换了 `.dev` key 但行为没变 | 旧构建缓存 | 正常情况 build.rs 会自动重编；若没触发，`cargo clean -p mold-management` 后重编 |
| 启动后云端拉取为 0 行 | 增量水位已最新 | 正常；要看全量可看日志「增量模式」标记 |
| 端口 5174/5175 占用 | 残留 vite | 找到 PID 后确认是本项目的 node 再杀 |
| PWA 更新后还是旧版 | Service Worker 缓存 | 无痕窗口 / 「我的 → 强制刷新」验证；重新部署 deploy-mobile-web.ps1 |
| App 登录/同步 Failed to fetch | 版本过旧或代理预检缺头 | 确认版本 ≥0.2.15；2026-09-03 已修复 range-unit 预检；仍不行看 app_diagnostics 自动上报 |
| App 检查更新无反应或提示旧版 | 热更 staged 未重启 | 完全退出 App 再打开（OTA 需二次冷启动）；APK 覆盖安装 |
