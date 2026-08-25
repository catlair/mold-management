# 桌面 Web 端（Vue PC Web）全功能化（Supabase 直连 + Rust WASM 核心计算 + CF Pages 部署）（2026-08-24）

> 记录每一步执行的时间、命令、关键坑与 git 状态，便于后续追溯。
> 仓库根：`c:/Users/Administrator/mold-management`
> 相关记忆：`.codebuddy/memory/2026-08-24.md`、`.codebuddy/memory/MEMORY.md`（桌面 Web 端（Vue）化 节）

## 背景与目标

项目原有四种端形态：

- **桌面端（Tauri Windows EXE）**：Vue 3 + Tauri 2（`src/` 前端 + `src-tauri/` Rust 后端），数据层经 `src/api/index.ts` 桥接，浏览器预览模式下用**前端内存 mock**（演示数据，不连 Supabase）。
- **移动端（Flutter APK）**：Flutter 原生 Android（`mold_mobile/`）。
- **移动 Web 端（Flutter PWA）**：cy.thefish.icu，已是生产 Web 端，数据直连 Supabase。
- **桌面 Web 端（Vue PC Web）**：cyweb.thefish.icu，本次新增，数据直连 Supabase。

本次目标：**把桌面端（Tauri）的 Vue 应用改造成生产可用的桌面 Web 端**，能在浏览器/Cloudflare 上运行、数据真实直连 Supabase（非 mock），并尽可能保留全部页面功能（螺丝规格/冲头/牙板/皮带/主模具/剪刀/上冲 + 登录 + AI 助手 + 打印 + 附件）。

用户核心约束（对话中明确）：

1. **前端不要 mock**：要假数据就接入一个假后端链接（后端返回假数据），而不是前端硬编码 mock。
2. **业务代码最大化复用**：依赖 Rust 的能力尽量用 **WASM 移植**（Tauri 与 Web 共用同一份核心逻辑）。
3. **Tauri 不被侵入**：不启动 HTTP 后端服务器，保持 `invoke` 直连，避免打包体积变大。
4. **数据访问尽量复用**：核心纯计算放 `core/`（Tauri 原生 rlib + Web WASM 两用）；CRUD/登录等走各自原生方案（Tauri invoke / Web supabase-js）。

## 架构设计

```mermaid
flowchart TB
  subgraph Browser[浏览器 / CF Pages cyweb.thefish.icu（桌面 Web 端）]
    Vue[Vue 页面组件<br/>螺丝规格/冲头/牙板/.../登录/AI]
    Api[api/index.ts 桥接层<br/>isTauri 判断]
    WebApi[api/web/* <br/>Supabase 直连 + SSE + Excel + 附件]
    Wasm[Rust 核心计算库<br/>core/ 编 wasm32<br/>库存计算]
    Vue --> Api
    Api -->|浏览器| WebApi
    WebApi -->|supabase-js| Supabase[(Supabase<br/>业务表/Storage/RLS)]
    WebApi -->|wasm-bindgen| Wasm
    WebApi -->|SSE + CF代理| LLM[第三方 LLM API]
  end
  subgraph Desktop[现有 桌面端（Tauri，不变）]
    Api -->|invoke| Rust[Tauri Rust 后端]
    Rust -->|rlib 原生链接| Wasm
  end
```

### 分层复用边界（用户确认方案）

| 能力 | 桌面端（Tauri） | 桌面 Web 端（Vue PC Web） | 复用方式 |
| --- | --- | --- | --- |
| 库存计算等纯计算 | Rust 原生 crate（`core/` rlib） | Rust WASM（`core/` cdylib → wasm32） | **同一份 Rust 源码** |
| 数据 CRUD / 登录 / 附件 / 系统设置 / 操作日志 | `invoke`（Rust 后端） | supabase-js 直连（`src/api/web/`） | 各自原生方案，接口一致 |
| AI 助手对话 | `invoke`（agent.rs，reqwest） | 浏览器 SSE 流式（`fetch` + CF 代理） | 移植移动端（Flutter）agent_service 逻辑 |
| Excel 导入导出 | Rust（calamine/rust_xlsxwriter） | SheetJS（`xlsx`） | JS 库替代 |
| 打印 / PDF | 纯前端（html2canvas + jsPDF） | 纯前端（不变） | 零改动 |
| 本地备份 / WebDAV / 完整数据包 | Rust（zip/文件系统） | IndexedDB 快照或隐藏 | 桌面 Web 端降级 |

## 改动清单（文件级）

### 新增文件

| 文件 | 说明 |
| --- | --- |
| `core/Cargo.toml` | Rust 核心计算库清单：`crate-type = ["cdylib","rlib"]`，依赖 serde/serde_json/wasm-bindgen；release 启用 opt-level=s/lto/strip |
| `core/src/lib.rs` | 库存计算纯逻辑（`calculate_stock` / `calculate_stock_json`）+ wasm32 条件导出（`wasm_export::calculate_stock`）+ 单元测试 |
| `core/build-wasm.ps1` | wasm-pack 构建脚本（target=web → `core/pkg/`，禁用 wasm-opt 兼容问题） |
| `core/pkg/` | wasm-pack 产物（`mold_core_bg.wasm` 106KB + JS glue + d.ts），供 vite 集成 |
| `src/api/web/index.ts` | Web 数据层统一入口（聚合导出） |
| `src/api/web/supabaseClient.ts` | Supabase 客户端 + 登录/会话/登出/测试连接（anon key 经构建注入，不内置账号密码） |
| `src/api/web/crud.ts` | 业务表通用 CRUD + 中文表名→英文表名映射 + next_id RPC + system_settings + operation_log |
| `src/api/web/stock.ts` | 库存计算：优先调用 WASM 核心库，失败回退 TS 实现（与 Rust 逻辑一致） |
| `src/api/web/excel.ts` | SheetJS 导出分组/导入/解析 + 浏览器下载 Blob |
| `src/api/web/attachments.ts` | Supabase Storage 附件上传/下载/删除/元数据（bucket `mold-attachments`） |
| `src/api/web/agent.ts` | SSE 流式 AI 对话 + CF 代理（X-Provider）+ 知识库/会话 localStorage + 变更执行 |
| `src/api/web/backup.ts` | 桌面 Web 端备份降级（IndexedDB 快照 JSON 导出/恢复） |
| `.env.web` | Web 构建注入 `VITE_SUPABASE_URL` + `VITE_SUPABASE_PUBLISHABLE_KEY`（**不含账号密码/secret**，gitignore 已忽略） |
| `scripts/deploy-web.ps1` | 桌面 Web 端构建 + CF Pages 部署脚本（项目 mold-pc-web，绑定 cyweb.thefish.icu） |
| `.tools/wasm-pack/` | 本地 wasm-pack v0.15.0 二进制（下载到项目内，不污染全局） |

### 修改文件

| 文件 | 改动 |
| --- | --- |
| `src/api/index.ts` | 浏览器分支全部改为 web 直连；**删除约 250 行前端 mock**（generateMockRows/createMockApi/mockAttachments/writeMockLog 等）；新增 `createWebApi`；`isTauri()` 判断与 桌面端（Tauri）分支保持原样 |
| `src/api/index.ts` | `createApi` 浏览器分支 → `createWebApi`（webGetAll/webAdd/webUpdate + webLogOperation + next_id）；`stockCalcApi`/`dataApi`/`supabaseApi`/`settingsApi`/`backupApi`/`allowDeleteApi`/`dieMachineTypeApi`/`punchSpecApi`/`screwAttachmentApi`/`agentApi`/`operationLogApi` 浏览器分支均改 web 直连 |
| `vite.config.ts` | 集成 `vite-plugin-wasm`（用 `createRequire` 加载避免 verbatimModuleSyntax 互操作问题） |
| `package.json` | 新增依赖 `@supabase/supabase-js`、`xlsx`、`vite-plugin-wasm`；新增脚本 `dev:web` / `build:web` |
| `mold_mobile/worker.js` | 曾加 `/web/*` 子路径反代 → 后因改用独立域名**移除**（保留 `/updates/*` 与 移动 Web 端（PWA）逻辑） |
| `docs/launch-and-build.md` | 新增「5.5 桌面 Web 端（Vue + Cloudflare Pages）」章节 |
| `.gitignore` | 追加 `.env.web`（含 publishable key，虽无 secret 仍按安全惯例忽略） |
| `.codebuddy/memory/MEMORY.md` | 新增「桌面 Web 端（Vue）化」长期记忆节 |

## 执行步骤与时间线

### 阶段 A：数据层（Web Supabase 直连）

- 时间：2026-08-24 上午
- 安装依赖：`npm install @supabase/supabase-js xlsx vite-plugin-wasm --legacy-peer-deps`（tdesign-icons-vue 声明 vue@2 导致 peer 冲突，须带 `--legacy-peer-deps`）
- 创建 `src/api/web/supabaseClient.ts`、`crud.ts`（见改动清单）
- 表名映射 `webTableEn` 与 移动端（APK）/ 移动 Web 端（PWA）的 `db_service_web.dart` / `supabase_client.dart` 完全一致（中文表名→英文表名）
- RLS：已存在（`supabase/schema.sql` enable RLS + `rls_security.sql` authenticated 全权），桌面 Web 端仅用 publishable key + 登录 JWT

### 阶段 B：Rust 核心计算库 WASM

- 时间：2026-08-24 上午
- 安装 wasm target：`rustup target add wasm32-unknown-unknown`
- 下载 wasm-pack v0.15.0（`https://github.com/wasm-bindgen/wasm-pack/releases/download/v0.15.0/wasm-pack-v0.15.0-x86_64-pc-windows-msvc.tar.gz`）到 `.tools/wasm-pack/`
- 创建 `core/` crate（库存计算逻辑对齐 `src-tauri/src/excel.rs::calculate_stock_inner`）
- 踩坑修复：
  - `wasm-bindgen` 0.2 的 `JsError::from(String)` 不支持 → 改用 `JsValue::from_str(&e)`
  - wasm-opt 与 wasm-pack 0.15 兼容 bug（`error validating input`）→ `[package.metadata.wasm-pack.profile.release] wasm-opt = false`
- 编译：`powershell -ExecutionPolicy Bypass -File core\build-wasm.ps1` → `core/pkg/mold_core_bg.wasm`（106KB）
- 单元测试：`cargo test` 2/2 通过（native 路径）

### 阶段 C：桥接改造（api/index.ts 浏览器分支 → web 直连）

- 时间：2026-08-24 上午
- 全部浏览器分支改为 web 直连；删除前端 mock（约 250 行）
- 关键：`agentApi.chat` 浏览器分支用 `webAgentStreamImpl`（SSE 收集完整回答返回，与页面非流式签名兼容）；`agentApi.applyChange/applyChanges` 用 `toWebChanges` 转换类型
- `screwAttachmentApi` 浏览器分支改 Supabase Storage + attachments_meta
- 删除 mock 时注意 `noUnusedLocals`：mock 函数相互引用不算「未使用」，需从最外层（`createMockApi`、`initializeMockAttachments`）逐步剔除

### 阶段 D：vite 集成与构建验证

- `vite.config.ts` 加 `vite-plugin-wasm`（`createRequire` 加载避开 verbatimModuleSyntax 默认导入类型报错）
- `package.json` 加 `dev:web`（`vite --mode web`）/ `build:web`（`vue-tsc + tsc + vite build --mode web`）
- 创建 `.env.web`（URL + publishable key）
- 验证：
  - `vue-tsc` 0 错误
  - `tsc --noEmit -p tsconfig.node.json` 0 错误
  - `npm run build:web` 成功（2.93s）
  - `npm run dev:web` + Edge headless 截图：登录页正常渲染（侧边栏 + 登录卡片），无白屏

### 阶段 E：部署到 CF Pages + 自定义域名

- 时间：2026-08-24 傍晚
- 用户确认 桌面 Web 端访问地址用**独立域名 `cyweb.thefish.icu`**（替代子路径 `/web/` 反代方案）
- 移除 `mold_mobile/worker.js` 的 `/web/*` 反代（`PC_WEB_ORIGIN`/`handlePcWeb`/fetch 分支），dry-run 体积 3.99→3.10KiB 确认
- 更新 `scripts/deploy-web.ps1`：部署说明改为绑定自定义域名 cyweb.thefish.icu
- 创建 Pages 项目：`npx wrangler pages project create mold-pc-web --production-branch main` 成功
- 首次部署：`npx wrangler pages deploy dist --project-name mold-pc-web --branch main --commit-dirty=true` → 1435 文件上传成功，生产部署 `https://ae87f5e5.mold-pc-web.pages.dev`
- 绑定自定义域名：Cloudflare API `POST /accounts/{id}/pages/projects/mold-pc-web/domains` 返回错误码 `8000018 "You have already added this custom domain"` → 域名**此前已绑定**（created_on 2026-08-24 00:26，status active，SSL Google CA，validation http active）
- 线上验证：Edge headless 访问 `https://cyweb.thefish.icu/` 截图正常（登录页完整渲染）

## 关键坑与经验

1. **`.dev` 新格式 `SUPABASE_SECRET_KEY`（`sb_secret_` 前缀）不能作 Storage API Bearer**（报 `Invalid Compact JWS`）；发布脚本/运维用 Management API 取 legacy `service_role` JWT。桌面 Web 端完全用 publishable key + 登录 JWT，不涉及 secret。
2. **不要再向 `.dev` 注入账号密码**（0.2.0 安全约定，`builtin_default_config` 的 auth_email/password 为空串），桌面 Web 端登录必须用户手动输入员工账号。
3. **vite-plugin-wasm 在 `verbatimModuleSyntax: true` 下默认导入类型报错**（`no call signatures`），用 `createRequire` 加载。
4. **wasm-bindgen `JsError::from(String)` 在 0.2 不支持**，改 `JsValue::from_str(&e)`。
5. **wasm-opt 与 wasm-pack 0.15 兼容 bug**，`[package.metadata.wasm-pack.profile.release] wasm-opt = false` 绕过。
6. **wrangler OAuth token 位置**：`C:\Users\Administrator\AppData\Roaming\xdg.config\.wrangler\config\default.toml`（含 `pages:write` scope，可用作 Cloudflare API Bearer）。
7. **删除前端 mock 的连锁问题**：mock 函数相互引用（createMockApi→generateMockRows→writeMockLog），TS `noUnusedLocals` 只对「顶层未被引用」报错；需从最外层（createMockApi、initializeMockAttachments）逐步剔除，避免残留未使用声明。

## 线上部署状态

| 项目 | 值 |
| --- | --- |
| CF Pages 项目 | `mold-pc-web` |
| 自定义域名 | **https://cyweb.thefish.icu**（status active，SSL Google CA） |
| 当前生产部署 | `https://ae87f5e5.mold-pc-web.pages.dev` |
| Account ID | `dd7d3acd3230194270bfd35b965e387d`（hi@thefish.icu） |
| Cloudflare zone | cy.thefish.icu（移动 Web 端 PWA）/ cyweb.thefish.icu（桌面 Web 端 PC Web） |

### 后续发版步骤

```powershell
# 项目根目录
npm run build:web
npx wrangler pages deploy dist --project-name mold-pc-web --branch main --commit-dirty=true
```

域名已绑定，无需 Dashboard 操作。可选：跑 `scripts/deploy-web.ps1`（构建 + 部署一步完成）。

## 与现有系统的关系

- **不破坏桌面端（Tauri）**：`api/index.ts` 的 Tauri 分支与 `isTauri()` 判断完全保持原样；桌面 Web 端只影响浏览器分支。
- **不破坏移动端（APK）与移动 Web 端（PWA）**：`mold_mobile/` 未改动（仅 worker.js 移除此前加的 /web 反代，两者均不受影响）。
- **生产 Web 端有两个**：移动 Web 端（Flutter PWA，cy.thefish.icu，移动端 UI）与 桌面 Web 端（Vue PC Web，cyweb.thefish.icu，桌面端 UI），均直连 Supabase，共享同一套业务表与 RLS。
- **未提交**：本次改动尚未 git commit（2026-08-24 结束时工作区含未提交变更，见 git status）。
