# 长期记忆（跨会话）

## 项目约定
- **删除文件/临时文件必须用脚本**（`execute_command` 里 `rm -f 路径`），不要用 delete_file 工具（agent 会有问题）。用户 2026-08-21 明确要求。
- **纯前端（Vue）改动只需 `npm run dev` 验证，不要跑 `build_desktop.ps1`**（那会触发 `npx tauri build` 含 Rust 编译，纯前端改动没必要）。只有改了 `src-tauri/*` 或 supabase SQL 才需全量 rebuild。用户 2026-08-22 明确。

## 双端自动更新（2026-08-23 上线）
- **架构**：更新文件存 Supabase Storage 公开 bucket `mold-updates`（持久源）→ 现有 CF Worker（cy.thefish.icu）`/updates/*` 反向代理 + Cache API 边缘缓存加速（**用户无 R2，不要再用 R2 方案**）。更新源 URL 一律 `https://cy.thefish.icu/updates/...`。
- **桌面端**：tauri-plugin-updater（前端 @tauri-apps/plugin-updater）。签名私钥 `src-tauri/updater.key`（gitignore，公钥在 tauri.conf.json plugins.updater.pubkey）。生成命令：`node node_modules/@tauri-apps/cli/tauri.js signer generate -w src-tauri/updater.key --password ''`（npx 不可用）。build_desktop.ps1 自动注入 TAURI_SIGNING_PRIVATE_KEY。update.json endpoint=`https://cy.thefish.icu/updates/update.json`。
- **⚠️ 2026-08-24 updater 密钥已重生成（0.2.1 起）**：原 updater.key 是 base64 包裹的 rsign 旧格式（URL-safe base64 含 `-`），Tauri v2 minisign 解析失败 → **历史上从未生成过 .sig，桌面自动更新从未可用**。已重新生成 minisign 密钥对，tauri.conf.json plugins.updater.pubkey 同步更新，发布 update.json 带签名自洽可用。
  - **签名命令坑**：`signer sign` 的 `-k`/`-f` 有 env 默认值冲突（TAURI_SIGNING_PRIVATE_KEY/PATH）；正确姿势：`$env:TAURI_SIGNING_PRIVATE_KEY=[IO.File]::ReadAllText('src-tauri/updater.key').Trim()` 后再 `node ... signer sign -p "" <exe>`。
  - **构建卡死坑（已解决）**：空密码私钥在 tauri build 打包阶段会弹交互式密码提示（`Decrypting updater signing key`，后台构建卡死无输出）。**已改用非空密码生成私钥**，密码存 `src-tauri/updater.key.pass`（gitignore），`build_desktop.ps1` 读入并注入 `TAURI_SIGNING_PRIVATE_KEY_PASSWORD`，构建自动签名成功。**无人值守构建必须用非空密码私钥 + updater.key.pass**。
- **PC 交互**：App.vue 启动静默 checkAndPrompt(true)；首次大弹窗（useUpdater.ts），点稍后 → localStorage `updater_dismissed_version` → 同版本后续只显示顶部小提示条（10s 自动收）；Settings.vue「软件更新」手动检查。非 Tauri 环境全静默。
- **移动端 APK**：more_page.dart 关于卡片「检查更新」（仅 !kIsWeb），update_check_service.dart 拉 mobile.json + compareVersions（split('-')[0] 兼容 APP_VERSION=0.2.1-<hash>）。PWA 靠 Service Worker 缓存破冰自动更新，零改动。
- **发布**：`scripts/publish-update.ps1`。关键坑：`.dev` 的新格式 `SUPABASE_SECRET_KEY`（sb_secret_ 前缀）**不能**作 Storage API Bearer（报 Invalid Compact JWS），发布脚本用 Management API `api-keys` 取 legacy `service_role` JWT 上传；bucket 用 database/query SQL 幂等创建。上传 json cacheControl=0，exe/apk=31536000。
  - **本机构建环境（2026-08-24 起）**：Windows 构建机**未安装 Flutter**，移动端 APK 无法在此 `build`/`publish`。发布桌面+Web 前需先把 `mold_mobile/build/app/outputs/flutter-apk/app-release.apk`（若有，是陈旧旧版本）移走，否则 publish-update.ps1 会自动检测并误将其标为新版本上传（apkUrl/mobile.json 版本错乱）。Supabase Storage 主机（`xdujtbamwdvayishwzqi.supabase.co`）本机偶发不可达（HTTP 000，而 api.supabase.com 正常），上传失败重试即可（安装包仅 ~27MB，非 50MB 限制）。
- **worker.js /updates 路由**：exe/apk 用 caches.default + cache.put 缓存（immutable），json 每次回源（no-cache），404 不下沉 SPA fallback。

## PC Vue Web 化（2026-08-24 完成，0.2.1 → 0.2.1 验证可部署）
- **架构**：PC Vue（src/）浏览器模式从「前端 mock」改为「一律直连 Supabase 云端真源」，要假数据接入假后端链接；Tauri 桌面端走 `invoke` 不受影响（isTauri 分支优先）。
- **核心复用**：新建 `core/` Rust 核心计算库（库存计算，crud 计算逻辑）→ 编译 `wasm32-unknown-unknown` + `cdylib` + `rlib`（同一份源码两用：Tauri 原生 rlib、Web WASM）。
- **Web 数据层** `src/api/web/`：supabaseClient（auth/会话）、crud（业务表 + 关联表 + system_settings + operation_log，next_id RPC）、stock（调 WASM，失败回退 TS）、attachments（Storage mold-attachments + attachments_meta）、excel（SheetJS 导入/导出/分组/箱标，EXPORT_GROUPS 复刻 Rust 端）、agent（SSE 流式 + CF 代理 X-Provider 头，移植 Flutter agent_service）、backup（IndexedDB 快照降级）。
- **桥接**：`src/api/index.ts` 浏览器分支全部改为 web 直连，删除前端 mock（generateMockRows、createMockApi、mockAttachments、writeMockLog 等约 250 行）。`createWebApi` 内部用 webGetAll/webAdd/webUpdate + webLogOperation，Tauri 分支与 isTauri 判断保持原样。
- **WASM 工具链**：wasm-pack v0.15.0 下载到 `.tools/wasm-pack/`（本地工具，不污染项目）。`core/build-wasm.ps1` 一键构建（target=web，禁用 wasm-opt 兼容问题）。`core/pkg/` 是 wasm 产物。`vite-plugin-wasm` 用 `createRequire` 加载避开 verbatimModuleSyntax 互操作问题。
- **vite 配置**：`vite.config.ts` 加 wasm 插件；`.env.web` 注入 VITE_SUPABASE_URL + publishable key（不含 secret/账号密码，安全）。`package.json` 加 `dev:web` / `build:web` 脚本。
- **部署**：`scripts/deploy-web.ps1` 构建 + wrangler pages deploy 到 mold-pc-web Pages 项目。**访问地址 https://cyweb.thefish.icu**（独立自定义域名，CF Pages 绑定，不经 Workers；2026-08-24 从子路径 /web/* 反代改为独立域名，worker.js 的 /web 反代已移除）。首次需用户在 CF Dashboard 创建 mold-pc-web Pages 项目并在 Custom domains 绑定 cyweb.thefish.icu。
- **关键坑**：
  - `.dev` 的新格式 `SUPABASE_SECRET_KEY`（sb_secret_ 前缀）已被 0.2.0 移除内置（auth_email/auth_password 为空串），所有登录必须手动输入。**不要再向 .dev 注入账号密码**。
  - vite-plugin-wasm 在 `verbatimModuleSyntax: true` 下默认导入类型报错，用 `createRequire` 加载。
  - wasm-bindgen `JsError::from(String)` 在 0.2 不支持，改用 `JsValue::from_str(&e)`。
  - wasm-opt 与 wasm-pack 0.15 有兼容性 bug，`[package.metadata.wasm-pack.profile.release] wasm-opt = false` 绕过。
  - 浏览器分支删除 mock 后 `writeMockLog`、`createMockApi` 等内部引用仍在，TS noUnusedLocals 报未使用；mock 函数相互依赖的内部引用不算「未使用」，所以删除要从最外层逐步剔除。
- **保留移动端记忆**：Flutter PWA（mold_mobile）本身就是生产 Web（cy.thefish.icu），数据直连 Supabase，**之前作为「已有 Web」存在**。本次新增的是 PC Vue Web（cy.thefish.icu/web/）—— Tauri 同款 UI/UX 的浏览器版本。

## 业务数据格式（务必先看真实数据，禁止臆造前缀/格式）
- **螺丝规格名称**格式：`{牙径} X {长度}[后缀]`，如 `4.2 X 13`、`2.6 x 12`、`3 X10`、`6390 3.5 X 38`。**无 M 前缀、无牙距**。乘号符号可为 `*`/`X`/`x`/`×`。`ScrewSpec.vue` 的 name placeholder 即 `如 4.2 X 13`。
- **牙板名称**格式：`[M]{直径}[-{牙距}][*{长度}][后缀]`，M 与牙距/乘号均可省略。真实样例：`M3-24`、`M1.7-48*6`、`M4.2-18X16`、`M6-2.6*45F`、`M2.5-0.45B`、`M4.2-14*19 D/W`、`6*16点焊`（无 M、无牙距，仅 `{直径}*{长度}{后缀}`）、`ST4.2*45`（非 M）。
  - 直径提取**不依赖 M 前缀**（裸 `6*16点焊` 也取直径 6）。
  - 牙距仅当存在 `-数字` 时才有：`>10` 视为 TPI 换算 mm（`25.4/牙数`），`≤10` 视为 mm 直接使用，无牙距 → 排同直径末。
  - B 后缀（如 `M2.5-0.45B`）排在 *长度 之前。

## PC 端缓存机制（2026-08-24，TTL 已重构为「本地持库 + 同步」）
- **桌面端（Tauri）本来就是「本地 SQLite 为真源 + 云端同步」**，无需额外缓存（`get_all_records`→`db::get_all` 读本地 SQLite）。
- **浏览器端（PC Web / cyweb.thefish.icu）与移动端 Web 一致的「本地持库 + 同步」模型**：
  - `src/api/web/cache.ts`：原生 IndexedDB 整表持库（DB `mold-management-cache`，store `tables`，key=中文表名，value={table,rows,savedAt}），API `getTableRows/setTableRows/upsertTableRows/deleteTableRow/removeRowsWhere/clearAll`。**无 TTL、无 cacheInvalidate**（因 npm peer 冲突不用 idb 库）。
  - `src/api/web/crud.ts`：`webGetAll/webGetById/webQueryWhere` **一律读本地持库**（不回源 Supabase）；写操作云端成功后**写透本地**。
  - `src/api/web/sync.ts`：`webSyncFromSupabase({force,onProgress})` 逐表 `updated_at > 水位` 增量/全量同步（水位存 localStorage `last_sync_at:<en>`），完成后广播 `mold:data-synced`（页面刷新）与 `mold:sync-status`（sync-bar）。
  - 触发：登录成功、Web 启动已登录（useAuthSession 联动）、Settings 手动同步（force 全量对账删除）。
  - 页面刷新：`useSyncRefresh(loadData)` composable（ScrewSpec/Punch/Die/Belt/MainMold/Scissor/UpperPunch/Inventory/GlobalSearch 已接入）。
  - **登出保留本地持库（离线只读）**；登录同步覆盖。**保持直连**：`webNextId`、`webTestConnection`、附件、系统设置。
- 桌面端与浏览器端数据层双轨：桌面端 SQLite 读写，浏览器端 IndexedDB 持库+Supabase 同步，改动时两端语义都要对齐。

## 打印排序实现（2026-08-22）
- 文件 `src/utils/specNameSort.ts`：导出 `parseScrewName`/`parseDieName`/`sortScrewSpecs`/`sortDies`，**两套规则严格分开不混用**。
  - 螺丝规格：`sortScrewSpecs` = 直径 → 长度 → 有无后缀(无前) → 头型 → 牙型。
  - 牙板：`sortDies` = 直径(非M排最后) → 牙距mm(>10 TPI) → B后缀 → *长度。
- 打印入口：`ScrewSpec.vue` 与 `Die.vue` 的 `runPrintAction` 用 `[...rows].sort(...)` 传入 `usePrint().print()`（拷贝后排序，不污染原表格）。
- 单元测试：`scripts/test-spec-name-sort.ts`，运行 `node --experimental-strip-types scripts/test-spec-name-sort.ts`（27 用例全过，用真实格式数据）。

## 螺丝×冲头定案（2026-08-22 用户拍板）
- **唯一真源 = `punch_screw_rel` 关联表**；`screw_spec.punch` 列退役，不再提供冲头来源（保存/显示/打印一律走关联表）。
- **冲头命名统一全称**（如 `JMP M26`、`JMF M30 A122 M=3.7`）；简写（`26P`）仅历史数据，保存时 `toFullName` 转全称。
- **定制属性是名称的一部分**（如 `A122 M=3.7`、`D=14.5`、`包边`、`特`、`T25 孔1.4`、`M=2.8`、`D=6.7`），带/不带是不同冲头，简写时必须**原样保留**（`JMF M30 A122 M=3.7` → `30F A122 M=3.7`，已验证正确）。
- **坯料规格（`12*15`/`18*18`/`14*25`）是独立字段**（`punch_info.spec`），不进名称；历史脏数据 `JMR M30 12*15` 归一为全称 `JMR M30`。
- 工具边界：`toFullName`/`toShortCode` 只认 `JM字母 M数字` 系列；`7985 M3`/`D 字`/`V 字`/`SNK 138`/`AMF #7`/`JMR T20 D=6.6` **无简写**（`JMR T20` 是 `JMR`+`T20` 非 `JMR M20`），本身即全称，原样使用。
- 验证脚本 `scripts/check-punch-names.ts`（`node --experimental-strip-types` 运行）。

### 显示策略（2026-08-22 最终定稿）
- **PC 表格冲头列** = 全称 + 全部关联冲头 + 规格（`JMP M45 14*25、JMP M45 18*18`）。
- **打印冲头列** = 简写 + 外显（isPrimary 优先，未设取第一个；不含规格）。
- **导出 Excel 冲头列** = 简写 + 全部 + 规格（Rust `excel.rs` 改导出逻辑）。
- **全称场景**：冲头库主表、编辑弹窗冲头下拉（右侧附规格）、冲头关联弹窗（名称+规格列）、入库/领用/关联选择器、冲头打印。
- **简写场景**：移动端螺丝规格列表（`punchShortDisplay`）。
- 主表 `screw_spec.punch` 退役：**只保留"无/空"语义**（无需冲头=无，未选择=空），不再存冲头名；真源=关联表。
