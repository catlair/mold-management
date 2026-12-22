# 更新日志

纯本地桌面单机版（Tauri 2 + Vue 3，`src/`、`src-tauri/`）。所有云端同步（Supabase）、WebDAV、移动端/Web 端已于 2026-12-22 从仓库移除；更早条目为云端架构时期的历史记录。

版本格式：`vX.Y.Z`。

---

## 移除 AI 助手（2026-12-22）

- 删除前端 AI 助手页 `src/views/Agent.vue`、路由 `/agent`、侧边栏入口、各业务页「问 AI」按钮（7 个页面）
- 删除 Rust 后端 `agent.rs` / `agent_cmds.rs` / `agent_exec.rs` / `secret_store.rs` 及全部 agent 相关 Tauri 命令
- 清理 `app_config.rs` 中 Agent 配置结构、内置服务商预设、记忆/知识库字段；`Config` 仅保留路径/备份/设置
- 移除依赖：`reqwest`（Rust）、`keyring`（Rust 各平台）、`marked`（前端）；删除 `src/utils/markdown.ts`、`src/config/zenModels.ts`
- 清理 `excel.rs` 中仅供 AI 使用的 Excel 差异对比代码
- 桌面端现为完全离线应用：无任何网络请求出口

---

## 移除 Supabase 与云端相关代码（2026-12-22）

- 删除 `supabase/`（schema / 迁移 / RLS / 云函数）与所有 Supabase 运维脚本（backup / migrate / prune / publish / deploy / 校验）
- 删除 `mobile-web/`（依赖 Supabase 的移动 App / PWA / Cloudflare Worker 代理）与 `mold_mobile/` 残留构建产物
- `shared/` 仅保留桌面端使用的纯工具（导出列定义、冲头命名、搜索归一化），移除共享 API 层（`shared/src/api/`）与 `@supabase/supabase-js` peer 依赖
- 删除 Supabase 相关 agent skills、开发记忆/计划与文档；重写 README、架构文档、构建文档为纯本地版
- 清理 `package.json`：移除 `prune:storage*`、移动端版本脚本、`tauri-plugin-hot-update-api` 依赖；`scripts/sync-version.mjs` 收敛为仅桌面端
- 移除跟踪的运行时数据（`data/attachments/`）；`.gitignore` 忽略之
- `build_desktop.ps1` 不再注入任何云端/更新签名环境变量

---

## 桌面端去网络化（未发版，2026-11-24）

> 本轮改造仅针对**桌面端**（`src/` + `src-tauri/`），移动端/PWA/桌面 Web 端保持原样。
> 桌面端自此为**纯本地应用**：所有业务数据只存本机 SQLite，不再连接 Supabase 云端、WebDAV 或更新服务器。

### 移除
- **Supabase 双写同步**：删除 `supabase.rs`/`outbox.rs`/`sync_cmds.rs` 与全部业务写路径的云端推送/取号钩子；业务 ID 改为本机数据文件内按前缀序号顺延生成（`generate_id`）
- **WebDAV 快照同步**：删除 `webdav_sync.rs` 与配置页 WebDAV 卡片、启动/退出自动上传
- **自动更新**：移除 `tauri-plugin-updater`（Rust 依赖、capabilities、tauri.conf.json endpoints/pubkey）与前端更新横幅、检查更新入口
- **登录体系**：删除登录页、路由守卫与 `useAuthSession`；个人中心改为展示运行模式/版本/构建信息
- **前端 Web 分支**：删除 `src/api/web/`（IndexedDB 持库 + Supabase 直连层）、`dev:web`/`build:web` 脚本、`vite-plugin-wasm` 与 `@supabase/supabase-js` 依赖
- **云端数据面**：操作日志/附件元数据/AI 知识库/AI 跨会话记忆不再推送云端；附件删除/读取改为纯本地

### 本地化改造
- **AI 助手保留**：LLM 请求仍按用户配置的接口地址直连（Key 存系统凭据库）；会话消息改存本机 `config` 同目录 `agent_conversations/<会话>.json`（单会话上限 500 条），知识库与跨会话记忆存 `config.json`
- 操作日志合并视图（本地+云端）改为纯本地视图；删除级联不再涉及云端补推

---

## 2026-09-17（标签打印：产品模板改为**只存本机**，不再上云）

### 背景
昨天为修「保存云端后刷新就没了 / 保存云端不能删除」把云端模板链路补全了；但云端这条路本身
没必要——**标签模板只有本机在用**，跨端同步带来的是凭据、RLS、列名大小写、静默失败一整串
故障面（昨天的线上事故正源于此）。主人定规：**标签只存储本地，不上云**。

### 变更
- 新增 `src/utils/boxLabelPresetStore.ts`：模板存储的纯函数实现（注入式 storage，无 Vue/Tauri 依赖）。
  - 键 `box-label-presets-v1`；**首次使用**（本机从未写过）用出厂内置模板初始化并立刻落盘，
    因此用户把模板删空后内置模板**不会复活**；
  - 保存按**品号** upsert（同品号覆盖、改品号即新增），删除按品号；
  - 兼容云端驼峰字段名（`repoNo`/`nameSpec`/`qadCode`…），便于日后从别处导入；
  - 写盘失败（隐私模式 / 配额满）返回 `false`，由调用方显式报错，不静默成功。
- `src/views/BoxLabel.vue`：
  - 移除全部云端读写（`list_/save_/delete_box_label_preset` 命令与 `box_label_preset` 直连），
    不再 import `invoke` / Supabase 客户端；
  - 对话框去掉「云端未加载 → 内置兜底」告警与「刷新」按钮，改为一行「模板仅保存在本机，不上传云端」；
  - **每一行模板都可删除**（原先只有带云端 id 的行才有删除入口），tooltip「删除该模板（仅本机）」；
  - 「存为模板」图标 `cloud-upload` → `save`；提示文案标注「（仅本机）」。
- 内置种子模板由 1 条增至 2 条（把原先在云端的两条录为**出厂内置**，切本地后不会丢）：
  `CHCQP00264`（st4.2X13 白色）、`CHCQP00307`（st4.8X13）；首条仍是 `CHCQP00264`，
  新增/清空标签的默认值取自首条。
- **云端残留**：`box_label_preset` 表与 Rust 三命令**保留未删**（已发布的 0.2.44 桌面端仍在调用它们），
  仅前端不再使用；云端现存 2 条记录未动（要清可另行处理）。
- 验证：`scripts/verify-boxlabel-local-presets.mjs`（`npm run verify:boxlabel-local-presets`）——
  源码不变量 + 存储模块行为单测（含删空不复活、损坏数据、写盘失败、驼峰兼容、序列化往返），
  **53 项断言全过**；旧的 `verify-boxlabel-preset-cloud.mjs` 已删除。
- 顺带修一个老坑：`deploy-web.ps1` / `deploy-mobile-web.ps1` / `build-mobile-tauri.ps1` 与
  `build_desktop.ps1` 同病 —— PowerShell 5.1 把原生命令的 stderr 输出记为 NativeCommandError，
  与 `$ErrorActionPreference="Stop"` 叠加后脚本在构建/部署刚开始输出时就被中断（现象：**exit 1、
  日志停在 vite chunk 列表、部署其实压根没跑**）。已统一改为「调用原生命令期间放宽错误策略 +
  以 `$LASTEXITCODE` 判定」，并把 wrangler 的 stderr 合并进日志（避免留下无上下文的错误横幅）。

### 交付
- 桌面 Web 端（pc.cy.thefish.icu）已部署：线上 `BoxLabel-DmcI9kSP.js` 已确认无任何云端调用、
  含本机存储键与「仅保存在本机」提示。
- **桌面端需重新编译**才能拿到本次改动（前端内嵌 exe）；未获指令前不动编译。

---

## 2026-09-17（规则定稿：版本号 = 全局单序列，发布端取「全局最新 + 1」，未发布端保持原号）

### 背景
围绕「版本号该怎么升」来回折腾了三轮，根子在我把「统一」理解错了：
- 第一轮：为交付桌面端删除功能，把四端一起升到 0.2.44，还建议移动端一起重打 APK —— 移动端毫无功能
  变化，不该升号也不该重打包。
- 第二轮：改成「两组各自独立演进」，又走偏 —— 那样桌面与移动各有一条序列，迟早出现**两个端各自
  消耗掉同一个号**（谁也说不清 0.3.100 是桌面发的还是移动发的），也允许把版本号往回退。

### 规则（定稿）
**版本号来自同一个全局递增序列，按发布单元分发：**

| 场景 | 结果 |
| --- | --- |
| 桌面 0.3.99 / 移动 0.3.98 → 发布移动端 | 移动 **0.3.100**，桌面仍 **0.3.99** |
| 随后发布桌面端 | 桌面 **0.3.101**，移动仍 **0.3.100** |
| 只发布桌面端（0.3.99 / 0.3.98） | 桌面 **0.3.100**，移动仍 **0.3.98** |
| 两端同时发布（都 0.3.99） | 两端都是 **0.3.100**（共用同一个新号） |

- 发布（= **实际交付**）才升号；**没参与本次发布的端保持原号** —— 各端号不同是常态，不是漂移。
- 「全局最新」= 各端当前版本的最大值（最近一次发布消耗掉的那个号）。
- 只有**某一端内部各定义点不一致**才算漂移，`--check` 查的就是这个；「各端必须相等」的旧契约废止。
- 号只前进不后退：不允许把某端版本号改回序列里已用过的号。

### 变更
- `scripts/sync-version.mjs` 重写：
  - 发布单元收敛为两个：**桌面端**（桌面 exe/安装包 + 桌面 Web，共用一份 `src/`）与
    **移动端**（移动 App APK + 移动 Web，共用一份 `mobile-web/`），各自权威源 + 4 个派生点。
  - `--bump [--group desktop|mobile|all]`：取「全局最新 + 1」写入目标端（默认桌面端）；
    `--set` 仍保留但**拒绝 ≤ 全局最新的号**（除非 `--force`）；`--dry-run` 只看不落盘。
  - `--check [--group …]`：校验各端组内自洽；`--require-latest`：发布前硬校验本端持有全局最新号。
- `package.json`：`version:bump` / `:mobile` / `:all`、`version:check[:desktop|:mobile]`、`version:sync`、
  `version:set`、`verify:version`；`prebuild:app` / `prebuild:web` 挂 `version:check:desktop`；
  `mobile-web` 的 `build` / `build:tauri` 前置 `version:check:mobile`。
- `publish-update.ps1` / `publish-mobile-tauri.ps1`：上传前硬校验「本次发布的这一端正好持有全局最新号」，
  不通过直接退出（防撞号）；node 写 stderr 会被 PS 误判为错误，已按 build 脚本同样方式放宽。
- 新增 `scripts/verify-version-sequence.mjs`（`npm run verify:version`）：在临时目录搭最小四端副本，
  用真实脚本跑发布动作，覆盖上表全部场景 + 依赖版本不被误改 + sync 修复漂移，**70 项断言全通过**。
- 文档与注释同步：`README.md`、本文件、`docs/launch-and-build.md`（发版前清单改为发布单元表）、
  `docs/mobile-stack-2026-09-03.md`、`vite.config.ts`、`mobile-web/vite.config.ts`、`src/utils/version.ts`、
  `publish-hot-update.ps1` / `publish-pc-hot-update.ps1` 注释。

### 判据
- `node scripts/sync-version.mjs --check` → 桌面端 0.2.44（5 个定义点一致）/ 移动端 0.2.44（5 个定义点一致）。
- `npm run verify:version` → 70 项断言全通过（含 0.3.99/0.3.98 → 0.3.100 → 0.3.101 的完整序列）。

---

## 2026-09-16（修：标签打印「保存云端后刷新就没了」+ 补云端模板删除）

### 修复
- **根因（一行 URL 参数写错列名）**：读 `box_label_preset` 用的是
  `order=createdAt.asc`，而本表的时间列实际叫 **`created_at`**（snake_case）——
  见 `supabase/migrate_2026-09-04_box_label_preset.sql`。PostgREST 直接返回
  **HTTP 400**：`column box_label_preset.createdAt does not exist`。
  于是**模板列表从来没成功读到过云端**；前端 `catch {}` 里又什么都不做（静默回退内置 JSON，
  内置 JSON 只有 1 条），观感就是「保存云端 → 刷新 → 没了」。
  实测确认：保存本身是成功的（云端确有 3 条模板），纯粹是**读**不出来。
  - 易混淆点：`agent_chat_messages` 的时间列**确实**叫 `"createdAt"`（带引号 camelCase）。
    两张表不同名，切勿照抄。
- `src-tauri/src/supabase.rs`：`fetch_box_label_presets` 改按 `created_at` 排序；
  同时把客户端从 `quick`（总超时 3s）换成常规 `client`（8s）——这是进页面的关键数据，
  宁可多等也不要静默失败退回旧模板。
- `src/views/BoxLabel.vue`：Web 分支 `.order('createdAt')` → `.order('created_at')`。

### 新增
- **云端模板删除**（此前只能增不能删）：
  - `supabase.rs` 新增 `delete_box_label_preset(id)`；用 `Prefer: return=representation`
    取回被删行，**删除 0 行时报错而不是报成功**（RLS 的 DELETE 策略不匹配时 PostgREST 会
    静默返回 204/空数组，只看状态码会把「没删掉」误报成成功）。
  - `records.rs` 新增同名 Tauri 命令，`lib.rs` 已注册。
  - 模板对话框每项右侧加删除按钮（仅云端行显示）+ 二次确认；内置兜底模板无 `id`，不提供删除入口。
  - `Preset` 增加 `id`；`loadPresets` 映射 `id`；保存后从云端重取一次补齐 `id`。

### 变更
- 模板对话框：加载失败时显示 warning 告警（含失败原因），并加「刷新」按钮；
  不再静默吞异常（本次事故被藏了 10 天，就是因为 catch 里空着）。
- 读到**空数组**时以云端为准（原实现把空数组也当作失败而保留内置兜底，
  会导致删光模板后内置模板又冒出来）。
- 历史行缺 QAD 编码的回填，只在**内置模板库中同品号**范围内进行；
  原实现会借用任意品号的 QAD 编码（写错标签），已移除该兜底。

### 兼容（已执行）
- `supabase/migrate_2026-09-16_box_label_preset_createdat_compat.sql`：
  给该表加只读生成列 `"createdAt"`（= `created_at`），并 `notify pgrst, 'reload schema'`。
  **目的**：让已经发出去、无法立即升级的旧客户端（桌面 0.2.43）无需重装就能马上读到云端模板。
  新代码不再使用该列，**全量升级后可 `drop column`**。
- 新增 `scripts/verify-boxlabel-preset-cloud.mjs`（`npm run verify:boxlabel-preset`）：
  源码不变量 + **真实云端存/读/删闭环**（临时行自动清理），25 项断言全通过。

### 交付（v0.2.44）
- 版本号：**发布桌面端 → 取「全局最新 + 1」= 0.2.44**（`npm run version:bump`，桌面端 5 个定义点）。
  移动端本次无功能变化，**不升号、不重新打包**（线上 APK 仍为 0.2.43）。
- 桌面端**已重新编译**（0.2.43 的安装包没有删除按钮——它是新增 Rust 命令，前端页面又内嵌在 exe 里，
  只能靠重打包交付）；兼容列让旧版读取即时恢复，但删除必须升级到本版。
- 判据（不用看日志，看界面即可区分新旧）：本版模板对话框底部是「刷新 / 关闭」，
  旧版是单个「取消」；每行来源标签本版显示蓝字「云端模板」，旧版为空白灰块。

---

## 2026-09-15（修：清空字段保存后仍保留旧值 —— 客户名清不掉）

### 修复
- **根因（桌面端与移动端同一处）**：TDesign 单选 Select 点「清除」后 `v-model` 变成 **`undefined`**
  （不是空串），见 `tdesign-vue-next/es/select/select.mjs` 的 `onClear`：
  `setInnerValue(props2.multiple ? [] : void 0, ...)`。而 **JSON 序列化会整键丢弃值为 `undefined` 的键**，
  于是保存时后端收到的数据里**根本没有这一列**，后端只按「收到哪些列」更新 → 该字段保持旧值。
  桌面端走 `invoke('update_record')`、移动/Web 端走 PostgREST `PATCH`，序列化行为一致，故**两端同时中招**。
- 桌面端 `src/api/index.ts`：新增 `normalizeWriteData`，`add` / `update` 提交前把 `undefined`/`null`
  归一为空串 —— **一处覆盖所有页面**（螺丝规格 / 冲头 / 牙板 …）。
- Web/移动端 `shared/src/api/crud.ts`：新增 `normalizeWritePayload`，`webAdd` / `webUpdate` 同口径归一；
  `webUpdate` 的业务唯一键查重也改用归一值（原先 `undefined` 会盖掉已有值，可能误判重复）。
- 移动端 `mobile-web/src/views/ScrewSpecForm.vue`：头型 / 牙型 / 线材 / 电镀 / 客户 5 个历史值下拉
  **补上 `clearable`** —— 此前**根本没有清除入口**，这才是「压根不能清空」的直接原因
  （桌面端同 5 个字段本就带 `clearable`，只受上面的序列化问题影响）。
- 新增 `scripts/verify-clear-field-fix.mjs`（`npm run verify:clear-field`）：复现根因（证明 `undefined` 丢键）
  + 从源码提取归一函数**真实求值**（非副本）+ 静态核对两端写入口与 `clearable`，共 **28 项断言**。

### 说明
- 清空与「未选择」的语义边界不变：归一为空串表达「该字段留空」；主表 `punch`/`die` 的
  「无 = 不需要 / 空 = 未选择」规则未受影响。
- 顺带修复 PC Web 部署卡顿：`scripts/deploy-web.ps1` 原先直接 `npx wrangler`，而根项目未声明该依赖，
  npx 会去 registry 现场下载（实测本机网络下阻塞 **35 分钟**）；现改为优先复用本地已安装的 wrangler
  （根 → `mobile-web/node_modules`），找不到才回退 npx。

---

## 2026-09-15（Supabase 存储回收：发布桶堆积 505MB → 58MB）

### 修复
- **根因**：四个发布脚本（`publish-update` / `publish-mobile-tauri` / `publish-hot-update` /
  `publish-pc-hot-update`）**只 POST 上传、没有任何回收逻辑**，历次安装包 / APK / 热更 bundle
  永久堆积。云端实测 `mold-updates` 桶 65 个对象 **505MB**（`mold-attachments` 真实附件才 17MB，
  数据库整体 14MB）—— 占空间的从来不是附件。最极端的是 `setup-0.2.6` 单版本堆了 6 个包。
- **本次回收**：按「桌面安装包留最新 2 个、APK 留最新 2 个、热更只留最新」删除 **56 个对象**，
  桶内 65 → **9 个对象、505MB → 58MB**（Storage 总占用 522MB → 75MB），释放约 **447MB**。
- **新增** `scripts/prune-supabase-storage.mjs`（`npm run prune:storage` / `:dry`），把回收
  固化为可复用工具：按类别保留最新 N 个（`--keep-setup` / `--keep-apk` / `--keep-hot` /
  `--keep-pc-hot`），清单类文件（`*.json` / `*.minisig`）全保留，并**强制保护线上三个清单
  （`update.json` / `tauri-mobile.json` / 热更 `manifest.json`）当前引用的对象** —— 无论数量
  策略怎么算都不删；解析不到受保护对象时直接中止。支持 `--dry-run` 预览。

### 说明
- 平台坑：`Invoke-RestMethod -Method Delete` 传 `{"prefixes":[...]}` 会被 Supabase 拒为
  `body/prefixes/0 must be string`（PowerShell 5.1 的 JSON 序列化不干净）；改用 Node/Python
  直连 HTTP 一次通过。

---

## 2026-09-15（软删迁移：补齐 `recent_orders`，表清单收敛为单一数组）

### 修复
- `supabase/migrate_2026-09-15_soft_delete.sql` 原先把业务表清单**抄了三份**（补列 / 挂触发器 /
  建索引各一份），其中**两份漏了 `recent_orders`**。全局同步表映射 `webTableEn`
  （`shared/src/api/crud.ts`）共 **31 张**，脚本实际只覆盖 **30 张** —— `recent_orders`
  只补了 `deleted_at` 列却**没挂 `BEFORE DELETE` 触发器**，物理删除照旧生效，
  等于这张表完全没被软删保护（正是本次事故要根除的那类漏网）。
- 重构为**单一 `tabs` 数组**驱动「补列 → 挂软删触发器 → 建有效行分区索引」，
  清单只有一处，从结构上消除漂移；并加「表不存在则跳过」分支，不阻断整批迁移。
- 修正文件末尾核对说明（应输出 31），并补一张逐表明细查询（期望全部 `trg=1 / cols=2`）。

### 部署记录
- 云端**已执行**（项目 `xdujtbamwdvayishwzqi`，脚本幂等，重复执行安全）。
  核对结果：**31 个软删触发器，`tgtype=11`（BEFORE DELETE FOR EACH ROW），全部 `enabled`**；
  31 张表 `deleted_at` / `deleted_by` 两列齐备。
- `recent_orders` 同时具备 `trg_recent_orders_updated`：软删写墓碑时会刷新 `updated_at`，
  各端下一次增量拉取即可拿到这条废弃标记。
- 迁移顺序不敏感：客户端在列缺失（42703 / PGRST204）时会回退物理删并告警，
  因此可先发客户端再跑迁移；但「墓碑分流（据 `deleted_at` 删本地已废弃行）」需迁移后才生效。

---

## 2026-09-15（标签打印：包装数量随「包数 × 单包数量」推导）

### 变更
- **包装数量不再是独立手填字段**：每箱总数量 = 包数（内包装数量）× 单包数量（最小包装数量）。
  标签上印的总数必须与实物装箱构成一致，否则标签总数与实际装箱对不上账
  （原始症状：实物「4包×2500=10000」，标签/二维码里却是别的数）。
- `src/views/BoxLabel.vue`：
  - 新增 `expectedPackQty()` / `isPackQtyAuto()` / `applyExpectedPackQty()`；
  - 新增联动 `watch`：改「包数」或「单包数量」→ 包装数量自动重算；
  - **人工值不被静默覆盖**：人工改写包装数量后，该行不再跟随构成，UI 显示橙色告警
    「与构成不符：X袋 × Y = Z PCS」并给出「按构成修正」一键回填
    （程序只判断与提示，不强行覆盖人工判断）；
  - 新建行 / 模板填充 / 历史 localStorage 数据统一按构成推导或校正
    （校正行数会 `console.info` 记录，便于排查）。
- UI：包装数量下方常驻公式行——一致时灰色「4袋 × 2500 = 10000 PCS（自动）」，不一致时橙色告警。

### 验证
- 新增 `scripts/verify-boxlabel-qty-derive.mjs`（`npm run verify:boxlabel-qty`）：headless 浏览器
  + CDP 驱动真实页面，**解码二维码实际内容**做断言，15 项全过——改单包 2500→3000 ⇒ 12000；
  改包数 4→6 ⇒ 18000；人工改 18500 ⇒ 告警且锁定不被覆盖；点「按构成修正」⇒ 21000 且告警消失；
  全程标签文本与二维码内数量一致。
- 反向验证（关键）：临时关闭联动后脚本 6 项断言 FAIL，精确复现「包装数量不随构成走」的旧行为，
  证明该脚本确实抓得住这个问题。

### 备注
- `src-tauri/src/excel.rs::export_box_labels` 是另一条 Excel 标签导出通道（当前前端未接线），
  其内嵌二维码同样使用 `pack_qty`；若将来启用，需在 Rust 侧同步补同一推导规则。

---

## 2026-09-15（标签打印：二维码与标签内容不同步修复）

### 修复
- **二维码内容不随标签更新**（用户实测：标签上「4包×2500=10000」，二维码里却还是旧数量）。
  根因在 `src/views/BoxLabel.vue`：二维码缓存 `qrMap` 以**行对象引用**为键，配合
  `generateQr` 开头的 `if (qrOf(row)) return` —— 行对象在编辑过程中引用恒定不变，
  于是**每行二维码只在首次生成，之后改数量 / 品号 / 送货时间 / 公司编码都永远复用旧图**；
  而标签文本走模板实时渲染，两边就此分叉。
- 改为**内容寻址缓存**（key = `qrContent(row)` 字符串）：内容变 → 键变 → 缓存天然失效并重新生成；
  内容相同的多行共享同一张图；改回原值可直接命中旧图（确定性可复现）。同时新增
  `pruneQrCache()` 丢弃表单已不再引用的条目。

### 验证（端到端，非仅静态检查）
- 新增回归脚本 `scripts/verify-boxlabel-qr-sync.mjs`（`npm run verify:boxlabel-qr`）：
  headless Chromium + CDP 驱动真实页面，改「包装数量」后用 jsQR **解码二维码实际内容**做断言。
- 实测铁证：标签 10000PCS ↔ 二维码 `02001-711179-20260915-10000`；改为 10111 后
  二维码内容同步为 `…-10111`；改回后精确回到原图。
- **反向验证**：临时把缓存语义还原为「按行对象」后，脚本如预期报 FAIL，并精确复现用户症状
  （标签 10111PCS、二维码仍是 `…-10000`）——证明该脚本确实能捕获此 bug，而非空跑。
- 前端类型检查 `vue-tsc` RC 0。

---

## 2026-09-15（四端版本号统一：单一权威源 + 防漂移契约）

**统一版本号：v0.2.43**（原状：桌面端 `0.2.8`、桌面 Web 端 `0.2.8`、移动 App `0.2.42` / Cargo `0.2.5`、
移动 Web 端 `0.2.36` —— 契约「自 v0.1.7 起各端版本号一致」已实质失效）。

### 修复
- **PC 端版本号严重落后**：桌面端停留在 `0.2.8`（2026-09-05 发布），而移动端已推进到 `0.2.42`。
  本次四端统一到 `0.2.43`，桌面端由此追平。

### 机制（防止再次漂移）
- 新增 `scripts/sync-version.mjs`：**根 `package.json` 的 `version` 为唯一权威源**，
  一键派生写入 7 个定义点——桌面端 `src-tauri/tauri.conf.json`、`src-tauri/Cargo.toml`、
  `src/utils/version.ts`（浏览器回退常量）；移动端 `mobile-web/package.json`、
  `mobile-web/src-tauri/tauri.conf.json`、`mobile-web/src-tauri/Cargo.toml`、
  Android `tauri.properties`（`versionName` + `versionCode`）。
  支持 `--check`（漂移校验，非零退出）与 `--set`（改号）。Cargo 段锚定 `[package]`，不误伤依赖。
- 新增 npm 命令 `version:sync` / `version:check` / `version:set`；
  **`build:app`、`build:web` 前置自动执行 `version:check`，版本漂移则构建直接失败**——
  把「人记得同步」换成「机器强制同步」。
- 桌面 Web 端（pc.cy.thefish.icu）此前只能显示硬编码回退常量，现改为构建期注入
  `__APP_VERSION__`（取自根 `package.json`），与其余三端同源。
- 热更 bundle 版本明确**不参与四端统一**：`tauri-plugin-hot-update` 水位线要求
  bundle 版本**严格大于壳版本**，故由 `publish-pc-hot-update.ps1` / `publish-hot-update.ps1`
  单独指定，必然高于统一版本号。
- 文档同步：`docs/launch-and-build.md`「发版前清单」、`docs/mobile-stack-2026-09-03.md` 改为
  指向单一权威源，删除过时的「三处手工同步」表述。

### 统一后各端动作（待执行）
| 端 | 版本 | 需要的动作 |
|---|---|---|
| 桌面端（Tauri Windows） | 0.2.43 | 重新编译 + 打安装包（含软删除一致性修复） |
| 桌面 Web 端（pc.cy.thefish.icu） | 0.2.43 | `scripts\deploy-web.ps1` |
| 移动 App（Tauri Android） | 0.2.43 | 重打 APK + `publish-mobile-tauri.ps1` |
| 移动 Web 端（cy.thefish.icu） | 0.2.43 | `scripts/deploy-mobile-web.ps1` |

> 注：已发布的热更包（PC `0.2.9`、移动 `0.2.42`）低于新壳版本，对新版壳不再适用（会被水位线正常拒绝）；
> 下次前端热更请使用 **>`0.2.43`** 的版本号。

---

## 2026-09-15（三端同步一致性：软删除 + 缺行自动补齐）

> 事故与根因完整记录见 `docs/incident-desktop-data-loss-2026-09-15.md`；
> 云端迁移脚本 `supabase/migrate_2026-09-15_soft_delete.sql`（幂等，可重复执行）。

### 云端（Supabase，需人工执行一次迁移）
- **删除改为「标记废弃」（软删除）**：31 张业务表补 `deleted_at` / `deleted_by`；
  挂 `BEFORE DELETE` 触发器，任何客户端（含旧版本）发出的物理 DELETE 都被自动改写为
  `UPDATE deleted_at = now()` 并取消删除。已废弃行的 id 恒在云端 id 集合内。

### 桌面端（Rust，需重新编译）
- **修复「同步成功 100+ 条、列表只剩最近几行」**：本地有效行数 < 云端有效行数时，
  忽略增量水位对该表**强制全量补齐**（此前水位只前进、从不校验本地是否缺行，缺行永不回补）。
- **根除误删路径**：删除依据从「云端 id 集合里没有该 id」的推断，改为云端明确给出的
  `deleted_at` 墓碑；`prune_absent_ids`（会删）改为 `report_absent_ids`（只报告不删除）。
  此前云端 id 列表一旦不完整（分页中断 / RLS 静默过滤 / 表名映射异常）就会把大量真实数据
  当孤儿误删且不可逆。
- `delete_row` 改软删除（云端未迁移时自动回退物理删并告警）；
  新增 `count_table` / `count_rows` / `delete_rows_by_key`；同步结果新增 `repaired` / `buried` / `drift`。

### Web 端 / PWA（`shared/src/api`）
- `cloudDeleteRow` / `webDeleteWhere` 改软删除；`pullTable` 按墓碑删除本地行、
  停用推断式 id 对账、新增「本地缺行强制全量补齐」守卫；同步消息如实报告补齐张数。

### 可见性
- 桌面端「数据备份」拉取提示与启动同步提示，如实显示「补齐 M 张表 / 清理 K 条已废弃记录」，
  以及「本地有 N 条记录云端不存在（已保留未删除）」这类差异（**绝不自动删除本地数据**）。

---

## v0.2.16→v0.2.33（2026-09-05~09-06，移动端写入链路事故与根治）

> 同一写入事故链（App 提示成功但云端未变/被同步回滚）的完整记录见
> `docs/incident-mobile-write-failed-fetch-2026-09-06.md`；「为何同源前端 Web 正常、App 需绕行」的
> 分析见 `docs/analysis-mobile-webview-vs-browser-2026-09-06.md`。相关提交已压缩为 3 个主题提交。

### 移动 App（Web 端同部署，0.2.19→0.2.33）
- **写入假成功链修复**（0.2.19~0.2.24）：删除/更新带受影响行数校验（RLS 静默过滤 200+0 行不再被当成功）、
  附件级联仅在云端删除真正生效后执行、同步先补推后拉取并保护本地 pending、IndexedDB 写失败不再静默、
  取号 RPC 重试+失败上报、网络自检探针区分 GET/POST 通道、静默路径全链诊断上报
- **壳内写通道根治**（0.2.28~0.2.30）：壳内 Android WebView 对 supabase-js 形态写请求（POST+扩展头）稳定
  `Failed to fetch`，GET 与最小头写正常、服务端已排除 → 所有云端写统一改 `minimalRest`（仅 apikey +
  Authorization + Content-Type）+ GET 回读校验；取号走最小头直连并修正 `/rest/v1`；errText 修
  `[object Object]` 序列化
- **UI 真实性/可见性收敛**（0.2.26~0.2.33）：入队返回 `_queued` 标记、表单不再谎报「已创建/已保存」；
  横幅方案历经 常驻→撤销→底部小横幅 + 更多页一行；离线入队提示去重（同刻多次入队只弹一条）

### 移动端 UI 布局事故（0.2.31~0.2.33，与载体无关）
- 「全屏无法关闭的弹窗」真因：待同步横幅被通用 `min-height:100dvh` 规则误命中 → fixed 整屏巨卡盖住全站，
  顶部顶出视口；已排除并加 `min-height:0` 防御
- tdesign Dialog 窄屏适配（顶对齐 + safe 边距 + 内容超高内部滚动），顶部 toast 补 safe-area 偏移

## v0.2.8（2026-09-05，桌面端）

### 桌面端
- **新增前端热更（OTA）通道**：与移动端 APK 同款插件（tauri-plugin-hot-update，支持桌面）。纯前端改动经 `scripts/publish-pc-hot-update.ps1` 签名发布到 `mold-updates/pc-hot-update/`，客户端启动 8s 后静默下载、**重启应用即生效**，无需重装安装包；manifest minisign 签名校验 + 坏包自动回滚（挂载即提交健康确认）。「检查更新」优先走热更通道，无热更包再提示完整安装包更新
- 依赖热更通道的客户端需先安装本次 0.2.8 安装包（内置热更插件），之后的前端改动均免重装

## v0.2.7（2026-09-04，桌面端）

### 桌面端
- **修复打开附件导致程序整体无响应（Windows"未响应/是否结束进程"）**：`get_screw_attachment_path` 此前是同步命令，云端同步来的附件首次打开时会在主线程上执行阻塞式云端懒下载（大附件可达数十秒），WebView 整窗白屏假死；现已与二进制读取一样移入 `spawn_blocking` 后台线程，主线程零阻塞
- **附件加载全程显式提示**：主区域加载期间显示"正在加载附件，请稍候…（大文件首次打开需要从云端下载）"遮罩，不再出现空白区域让用户误判卡死；加载中快速切换附件时丢弃过期结果，防止旧内容覆盖新选择

## v0.2.6（2026-09-04，桌面端）

### 桌面端
- **修复自动更新进度始终 0%**：`Progress` 事件只带本次分片长度，此前未累计、也未用 `Started.contentLength` 计算百分比；现按累计字节实时显示真实进度
- **更新支持后台下载**：点击「立即更新」后不再弹出阻塞式进度弹窗，改为顶部提示条实时显示「百分比 + 已下载/总大小」，期间可正常使用软件；下载完成后自动运行安装包并重启
- **附件大图卡顿/无响应修复**：桌面端读取附件不再整份 base64 过 IPC（大图会生成 20-30MB 字符串卡死界面），改为 Rust 返回本地路径 + Tauri asset 协议直读文件（懒下载逻辑不变）
- **附件预览支持鼠标缩放/平移**：滚轮以光标为锚点缩放（20%–500%）；手型工具拖拽或任意工具下按住中键拖拽平移；双击画布/工具栏复位
- **登录页新增记住账号密码**：点登录即保存（不依赖登录成功），下次自动回填
- **发版脚本**：`publish-update.ps1` 支持 `-NotesFile`（UTF-8 文件传入更新说明），规避命令行中文乱码；curl 上传改 .NET 栈

## v0.2.15（2026-09-03）

### 移动端（Web + Tauri App）
- **同步修复**：无 `id` 主键的库存汇总表（punch_stock 等 6 张）按各自主键全量同步，修复 `42703 column does not exist`
- **登录/同步链路走 CF 代理**（cy.thefish.icu/api/supabase），修复国内直连 supabase.co 不稳定；补全代理 CORS 预检 `range-unit` 头（修复壳内分页同步 `Failed to fetch`）
- **失败可复制 + 自动上报**：登录/同步失败弹框可一键复制，并自动写入云端 `app_diagnostics` 表（匿名写、服务端读），排障无需人工转发
- **记住账号密码**：点登录即保存，更新/重开自动回填
- **App 内完整版更新**：「我的 → 检查更新」可直接发现并下载新 APK（复用 tauri-mobile.json 清单）
- **Flutter 移动端退役**：移除 `mold_mobile/` Flutter 源码并删除该目录；Cloudflare Worker 部署文件并入 `mobile-web/worker/`（单一移动 Web 目录）

### Web 端
- 沿用移动端同一套同步修复与错误上报（cy.thefish.icu / 移动 Web PWA）

## v0.2.4（2026-08-25，测试版）

### 操作日志模块修复（四端）
- **桌面 Web 端日志此前完全未记录**：写入键名与云端实际列名（驼峰 `tableName`/`recordId`）不匹配被静默吞掉，已对齐
- **「对象 / 记录 ID」列显示为空**：Web 读取映射用了蛇形列名，现兼容两种命名；桌面端 Tauri 调用参数改为 v2 约定的驼峰（此前会导致命令反序列化失败、本地日志漏记）
- **操作人统一显示名称**：云端触发器改写 `user` 为账号显示名（`auth.users.raw_user_meta_data.display`，缺省回退邮箱前缀），存量 79 条邮箱记录已一次性回填；未登录的 service_role 写入保留客户端值

## v0.2.3（2026-08-25）

### 桌面端
- **修复同步永久转圈/无响应**：`auth_bearer` Mutex 重入死锁根因修复；records/sync_cmds 等命令改 async + spawn_blocking，网络不再阻塞主线程
- **云端推送改造**：本地写先入 outbox 队列再由单一后台线程有序 drain，消除乱序覆盖与退出丢变更窗口；outbox 增加批次上限与连续失败熔断，`remain` 计数修正
- **登录会话加固**：token 刷新加锁去竞态，网络瞬断不再误清会话登出；刷新后的 token 持久化，减少重复登录
- **删除级联事务化**：主记录+关联表+库存汇总一次性事务清理，失败可安全重试；请求增加 connect_timeout(8s)
- **updater 修复**：重新生成 minisign 密钥对（旧 rsign 格式无法被 Tauri v2 解析，自动更新历史上从未可用），构建注入非空密码自动签名

### 桌面 Web 端（cyweb / pc.cy.thefish.icu）
- **离线可写**：IndexedDB 本地缓存 + 水位增量同步 + localStorage outbox 离线队列，`OL-` 临时 ID 联网后自动换号并重写外键引用（idMap 持久化）
- **Excel 与桌面端统一**：导入导出下沉 mold_core（WASM，calamine + rust_xlsxwriter 同源解析），导入改整表替换；导出分组键与桌面端对齐（修复全部分组报「未知导出分组」）
- **错误处理修正**：云端写冲突/权限拒绝即时报错（不再误报离线成功静默覆盖）；导入结果按表展示成功/失败数；文件选择取消正确返回；同步前快照回滚同时重置水位

### 移动端
- **密钥安全**：Supabase service key 与 AI apiKey 迁移至 flutter_secure_storage（修复迁移后明文残留回写），secure storage 异常不再导致配置丢失
- 重复规格检测横幅随输入实时刷新；外链打开失败给出提示

### 工具链
- 备份恢复：整表列集校验 + SHA256 完整性验证前置；schema.sql 触发器幂等化；publish-update 对显式指定的 APK 路径缺失改为硬失败
- 四端版本号统一至 0.2.3（移动端 build 号 +8）

## v0.2.2（2026-08-24）

### 桌面端 / 桌面 Web 端
- **Excel 导出两端对齐**：桌面端 `db.rs` 改为按列名取数（不再按位置），修复新增字段后数据与表头错位；桌面 Web 端改用 exceljs 重写导出（深蓝加粗居中表头、数据行居中+边框+隔行底色、冻结首行、自适应列宽、全中文表头，并聚合 punch 列），导出效果与桌面端一致
- **依赖治理**：移除未被源码引用的 Vue2 图标包 `tdesign-icons-vue`，改用 Vue3 的 `tdesign-icons-vue-next`，消除 `npm install` 的 peer 冲突（之后不再需要 `--legacy-peer-deps`）

## v0.2.1（2026-08-23）

### 桌面端
- **自动更新**：集成 Tauri 官方 updater——应用启动后静默检查新版本，首次弹出详细更新说明对话框（立即更新/稍后），选择「稍后」后同版本后续启动仅显示顶部小提示条，不打扰工作流；「设置 → 软件更新」可手动检查
- 安装包经签名密钥（Tauri signer）校验，防止篡改；下载进度实时显示，更新完成后自动重启
- 更新文件托管于 Supabase Storage，经 Cloudflare 边缘加速分发（大文件边缘缓存）

### 移动端
- **APK 检查更新**：「更多 → 关于」新增「检查更新」入口，联网比对最新版本，有新版弹窗展示版本与说明并提供「去下载」（跳转浏览器下载 APK）；无新版提示已是最新
- 移动 Web 端（PWA）沿用现有 Service Worker 缓存破冰机制，发布即自动更新

## v0.1.8（2026-08-16）

### 移动端
- **冲头搜索彻底修复**：选择器搜索改为模糊包含匹配——搜 `3` 命中所有含 `3` 的名称，搜 `30` 命中含 `30` 的（后者是前者子集）；冲头特殊语法 `30r` 同时匹配 `30R` 与 `jmr m30`
- **修复 0.1.8 回归**：`matchPunchNames` 严格等价导致输入任何关键字都空结果，改为 `punchNameContains` 模糊包含 + 简写/全写兼容
- **冲头显示与搜索分离**：显示保留原始大小写（`30r` 不强制转 `30R`，`JMR M30` 规则内转 `30R`），搜索时大小写容错
- **关联选择器搜索只匹配名称**：牙板按名称命中（机型/线径不再参与）；冲头按名称（简写/全写兼容）
- **编辑页冲头搜索修复**：`matchFilter` 从"名称+规格"组合串切分导致全写名称（`JMP M20`）被截断，改为直接取 `name` 字段匹配
- **选择器三处优化**：
  - 搜索时隐藏「无」选项（未输入关键字时保留在顶部）
  - 弹窗加高（0.72→0.78）并避开键盘（`viewInsets` 上移）
  - 牙板搜索增加**线径**目标（名称或线径命中即可）

### 桌面端
- **桌面端数据存储优化**（首次四端统一版本）：
  - 性能：`get_by_id` 走 SQL 索引、`update_row` 不再预读全表、`generate_id` 用 SQL 聚合
  - 可靠性：新增/修改/删除写入包**事务**原子提交；Supabase 双写失败入 **outbox 重试队列**（启动自动重放 + 界面「补推待同步」按钮）
  - 存储：WAL checkpoint 收敛（快照/备份前 + 退出时），控制 `-wal` 文件膨胀

## v0.1.7（2026-08-16）

### 移动端
- **冲头简写↔全写显示/搜索分离**：
  - 显示：列表统一简写（`JMP M20 → 20P`），大小写准确（`30r` 保留原样，不强制大写）
  - 搜索：大小写容错（`20P` / `20p` / `jmp m20` 均命中 `JMP M20`）

## v0.1.6（2026-08-15）

### 双端
- **「无」与「未选择」明确区分**：`无`=不需要（以后不变，存 `'无'`）；`未选择`=不清楚（以后会改，存空）
- 螺丝详情页：主表 `punch`/`die` 为「无」时显示「无需冲头/无需牙板」；未选择显示「无关联冲头/牙板」
- 选择器增加「无」选项，编辑回显保留「无」

### 移动端
- AI 会话记住上次使用，打开不再自动切到最新

## v0.1.5（2026-08-15）

### 移动端
- AI 会话新建黑屏修复（先切 UI 再持久化、越界防护、异步异常捕获）
- 错误日志查看/复制
- AI 单会话内回复乱序修复（按 id 排序）+ 新建/切换会话作废旧流式任务（令牌机制防卡死）

## v0.1.4（2026-08-14）

### 双端
- AI 输入本地图片、编辑重发云端修复
- 桌面端 Supabase key 内置

### 移动端
- AI 记忆上云（agent_memory 云端同步）

## v0.1.3（2026-08-13）

### 双端
- AI 知识库云端同步
- App 更名「螺丝管理」

### 移动端
- 真实感螺丝图标

## v0.1.2（2026-08-12）

### 双端
- AI 助手多会话云端同步、多配置可选
- 复制/重试/编辑重发能力
- BoxLabel 标签功能

## v0.1.1（2026-08-11）

### 移动端
- AI 助手首个版本

---

## 桌面端早期功能（v0.1.0 阶段，双端版本未统一）

- 螺丝规格表全屏功能（窗口全屏 + 表格覆盖）
- 冲头材质改为非必填
- 所有信息表添加备注列，统一列宽
- 库存汇总表格水平居中
- 新设计侧边栏图标和桌面图标
- 用 Rust 重写后端，移除 JS sidecar
- 数据存储演进：SQLite + 坚果云 WebDAV → **Supabase 云端真源 + 本地 SQLite 副本（双写）**
