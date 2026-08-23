# 长期记忆（跨会话）

## 项目约定
- **删除文件/临时文件必须用脚本**（`execute_command` 里 `rm -f 路径`），不要用 delete_file 工具（agent 会有问题）。用户 2026-08-21 明确要求。
- **纯前端（Vue）改动只需 `npm run dev` 验证，不要跑 `build_desktop.ps1`**（那会触发 `npx tauri build` 含 Rust 编译，纯前端改动没必要）。只有改了 `src-tauri/*` 或 supabase SQL 才需全量 rebuild。用户 2026-08-22 明确。

## 双端自动更新（2026-08-23 上线）
- **架构**：更新文件存 Supabase Storage 公开 bucket `mold-updates`（持久源）→ 现有 CF Worker（cy.thefish.icu）`/updates/*` 反向代理 + Cache API 边缘缓存加速（**用户无 R2，不要再用 R2 方案**）。更新源 URL 一律 `https://cy.thefish.icu/updates/...`。
- **桌面端**：tauri-plugin-updater（前端 @tauri-apps/plugin-updater）。签名私钥 `src-tauri/updater.key`（gitignore，公钥在 tauri.conf.json plugins.updater.pubkey）。生成命令：`node node_modules/@tauri-apps/cli/tauri.js signer generate -w src-tauri/updater.key --password ''`（npx 不可用）。build_desktop.ps1 自动注入 TAURI_SIGNING_PRIVATE_KEY。update.json endpoint=`https://cy.thefish.icu/updates/update.json`。
- **PC 交互**：App.vue 启动静默 checkAndPrompt(true)；首次大弹窗（useUpdater.ts），点稍后 → localStorage `updater_dismissed_version` → 同版本后续只显示顶部小提示条（10s 自动收）；Settings.vue「软件更新」手动检查。非 Tauri 环境全静默。
- **移动端 APK**：more_page.dart 关于卡片「检查更新」（仅 !kIsWeb），update_check_service.dart 拉 mobile.json + compareVersions（split('-')[0] 兼容 APP_VERSION=0.2.1-<hash>）。PWA 靠 Service Worker 缓存破冰自动更新，零改动。
- **发布**：`scripts/publish-update.ps1`。关键坑：`.dev` 的新格式 `SUPABASE_SECRET_KEY`（sb_secret_ 前缀）**不能**作 Storage API Bearer（报 Invalid Compact JWS），发布脚本用 Management API `api-keys` 取 legacy `service_role` JWT 上传；bucket 用 database/query SQL 幂等创建。上传 json cacheControl=0，exe/apk=31536000。
- **worker.js /updates 路由**：exe/apk 用 caches.default + cache.put 缓存（immutable），json 每次回源（no-cache），404 不下沉 SPA fallback。

## 业务数据格式（务必先看真实数据，禁止臆造前缀/格式）
- **螺丝规格名称**格式：`{牙径} X {长度}[后缀]`，如 `4.2 X 13`、`2.6 x 12`、`3 X10`、`6390 3.5 X 38`。**无 M 前缀、无牙距**。乘号符号可为 `*`/`X`/`x`/`×`。`ScrewSpec.vue` 的 name placeholder 即 `如 4.2 X 13`。
- **牙板名称**格式：`[M]{直径}[-{牙距}][*{长度}][后缀]`，M 与牙距/乘号均可省略。真实样例：`M3-24`、`M1.7-48*6`、`M4.2-18X16`、`M6-2.6*45F`、`M2.5-0.45B`、`M4.2-14*19 D/W`、`6*16点焊`（无 M、无牙距，仅 `{直径}*{长度}{后缀}`）、`ST4.2*45`（非 M）。
  - 直径提取**不依赖 M 前缀**（裸 `6*16点焊` 也取直径 6）。
  - 牙距仅当存在 `-数字` 时才有：`>10` 视为 TPI 换算 mm（`25.4/牙数`），`≤10` 视为 mm 直接使用，无牙距 → 排同直径末。
  - B 后缀（如 `M2.5-0.45B`）排在 *长度 之前。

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
