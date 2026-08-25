# 桌面 Web 端 缓存与发版改动代码审查报告（2026-08-24）

- **生成日期**：2026-08-24
- **审查范围**：本会话（2026-08-24）未提交的改动，**重点**为 桌面 Web 端「本地 IndexedDB 持库 + Supabase 水位同步」缓存机制重构；**其次**为 移动 Web 端（PWA）下载按钮、PC 版本 git hash、下载链接走 CF 代理、桌面 updater 签名修复、publish/deploy 脚本编码修复。
- **方法**：code-explorer 子代理跨文件核对（写透覆盖 / 读路径 / 直连写点 / 四端语义），主代理复核关键发现（R1 webNextId、R2 agent apiKey）。
- **说明**：行号基于当前源码静态分析，可能随后续改动偏移。本报告与全项目审查报告 `docs/code-review-2026-08-24.md`（Vue/Rust/Flutter/SQL 四端，含 7 个🔴阻断）**互补**：后者覆盖全项目历史问题，本报告聚焦本次缓存/发版改动。
- **结论**：缓存架构（本地持库 + 水位增量同步 + 写透本地 + 事件刷新）设计合理，与移动端（APK）/移动 Web 端（PWA）/桌面端（Tauri）核心语义一致；写透覆盖完整、业务表零直连绕过。但存在 **1 个阻断级缺陷（R1 webNextId 恒返回 null）** 与 **3 个风险级问题**，需在 0.2.2 优先处理。

## 一、审查范围与改动文件

| 模块 | 文件 | 改动 |
|---|---|---|
| 缓存核心 | `src/api/web/cache.ts` | 重写：IndexedDB 整表持库（getTableRows/setTableRows/upsertTableRows/deleteTableRow/removeRowsWhere/hasAnyData/clearAll），去 TTL |
| 同步编排 | `src/api/web/sync.ts`（新） | `webSyncFromSupabase`：逐表 updated_at 水位增量/全量、整轮成功后统一推水位、重试 3 次、isSyncing、dataVersion、`mold:data-synced`/`mold:sync-status` 事件 |
| 业务数据层 | `src/api/web/crud.ts` | `webGetAll/webGetById/webQueryWhere` 一律读本地；`webAdd/Update/Delete/DeleteWhere` 云端成功后写透本地 |
| 批量写透 | `src/api/web/backup.ts`、`agent.ts` | `webRestoreBackup`/`webApplyAgentChanges` 写透本地 |
| 会话联动 | `src/api/web/supabaseClient.ts`、`src/composables/useAuthSession.ts` | 移除 login/logout 清缓存；登录成功/启动已登录触发同步 |
| UI 接入 | `src/composables/useSyncRefresh.ts`（新）、`src/App.vue`、`src/views/Settings.vue` | sync-bar 监听 `mold:sync-status`；手动同步入口（force 全量）；页面 `mold:data-synced` 自动刷新 |
| 页面接入 | `ScrewSpec/Punch/Die/Belt/MainMold/Scissor/UpperPunch/Inventory.vue` + `GlobalSearch.vue` | `useSyncRefresh(loadData)` / 失效搜索缓存 |
| 下载/版本 | `src/utils/version.ts`、`src/composables/useDownloadLinks.ts`、`mold_mobile/lib/ui/more_page.dart`、`mold_mobile/lib/services/update_check_service.dart` | PC 版本 git hash；下载链接走 CF 代理；移动 Web 端（PWA）内桌面端 exe 下载按钮 |
| 签名/脚本 | `src-tauri/tauri.conf.json`、`updater.key.pub`、`build_desktop.ps1`、`scripts/publish-update.ps1`、`scripts/deploy-web.ps1`、`.gitignore` | minisign 密钥重生成 + 密码注入；脚本 UTF-8 BOM；发布直链改 CF |

## 二、发现统计与分级

| 级别 | 数量 | 编号 |
|---|---|---|
| 🔴 阻断 | 1 | R1 |
| 🟡 风险 | 3 | R2、R3、R4 |
| 🟢 改进 | 5 | G1–G5 |

### 🔴 R1. `webNextId` 无法读取 RPC 返回值 → 桌面 Web 端新增记录拿不到全局唯一 ID（阻断）

- **位置**：`src/api/web/crud.ts:53-61`
- **代码**：
  ```ts
  const res = (await getSupabase().rpc('next_id', { p_seq: seqName, p_prefix: prefix })) as unknown
  const text = res as string | null
  return text && typeof text === 'string' && text.length ? text : null
  ```
- **问题（复合，两层）**：
  1. **解析错误**：supabase-js v2（本项目 `^2.112.3`）的 `.rpc()` 返回 **PostgrestResponse 对象** `{ data, error, count, status, statusText }`，不是裸字符串（未链式 `.select().single()`）。因此 `typeof res === 'string'` **恒为 false**，`webNextId` 恒返回 `null`。
  2. **入参口径跨端不一致**：`TABLE_ID_SEQ`（`crud.ts:64-84`）的 seq 名与前缀与桌面端 `supabase.rs:191-219 sheet_seq`、移动端 `kTableSeqName` **不一致**——例如螺丝规格桌面/移动端用 `('screw_spec','LS')`，桌面 Web 端用 `('screw_spec_seq','SCREW')`；冲头桌面/移动端 `('punch','CT')`，PC 用 `('punch_info_seq','PUNCH')`。即使修复解析，桌面 Web 端申请到的 id 格式（`SCREW…`/`PUNCH…`）也与既有数据（`LS…`/`CT…`）不同，破坏全局唯一 ID 语义。
- **影响链**：`createWebApi.add`（`src/api/index.ts:88-103`）在 `if (!payload.id)` 时调 `webNextIdForTableImpl`，newId 恒 null → payload 不带 id → `webAdd`（`crud.ts:119`）以无 id payload 走 `insert`。云端表 id 为主键且无默认值（id 由 next_id 分配），insert 触发「null value in column id violates not-null constraint」→ **桌面 Web 端所有新增操作失败**。
- **对照**：桌面端 `supabase.rs:842-858` 直接 POST `/rest/v1/rpc/next_id`，`resp.text()` 取裸 JSON 字符串去引号（PostgREST 对标量 RPC 返回裸字符串）；移动端 `supabase_client.dart:133-140` 直接 `await client.rpc(...)` 返回标量字符串（supabase-dart 对标量 RPC 直接返回值）。两端口径一致，仅 桌面 Web 端错误。
- **建议**：
  1. 解析：改 `const { data } = await getSupabase().rpc(...)`，返回 `typeof data === 'string' && data.length ? data : null`。
  2. 入参：`TABLE_ID_SEQ` 的 seq 名与前缀**逐表对齐桌面端 `supabase.rs sheet_seq`**（`screw_spec/LS`、`punch/CT`、`die/YB`、`belt/PD`、`main_mold/ZM`、`scissor/JD`、`upper_punch/SC` 等），否则修好解析后 id 仍与既有数据口径不一致。

### 🟡 R2. AI Agent API Key 明文存 localStorage（安全）

- **位置**：`src/api/web/agent.ts:33-48`
- **问题**：`mold-web-agent-configs` 以 JSON 明文持久化 `WebAgentConfig.apiKey`（`webGetAgentConfigs`/`webSaveAgentConfigs`）。同源 XSS 或同域脚本可直接窃取第三方 LLM API Key。
- **建议**：apiKey 改用 sessionStorage 或加密（WebCrypto）存储；登出时清除；序列化时对 apiKey 脱敏。

### 🟡 R3. `webRestoreBackup` 统一打 `updated_at=now` 覆盖语义

- **位置**：`src/api/web/backup.ts:60-68`
- **问题**：恢复把被恢复行 `updated_at` 统一写为当前时间并云端 upsert。后果：① 覆盖被恢复行原有的 updated_at 时间语义；② 其他端旧水位增量会重复拉到这些行（幂等无害）；③ 多端并行时，恢复快照可能以 last-write-wins 覆盖其他端刚提交的改动。
- **建议**：恢复前二次确认「将覆盖云端同名数据」；或恢复后推进受影响表水位到 now，避免重复拉取。

### 🟡 R4. Web 同步缺少「同步前本地备份」双保险

- **位置**：`src/api/web/sync.ts`（整轮同步前无备份）
- **对照**：桌面端 `src-tauri/src/sync_cmds.rs` 与移动端 `sync_service.dart` 均在同步前备份本地库；桌面 Web 端没有。若云端数据被误操作，force 全量会整表覆盖本地持库且无回滚点。
- **建议**：force 全量前导出一次 IndexedDB 快照（可复用 `webExportBackup` 的 JSON 形态）到 IndexedDB 备份 store。

### 🟢 G1. 水位推进缺少「仅大于才推进」保护

- **位置**：`src/api/web/sync.ts:124`
- **问题**：增量命中即 `writeWatermark(en, maxUpdatedAt(rows))` 无条件覆盖；移动端（APK）/移动 Web 端（PWA）/桌面端（Tauri）仅在 `latest > watermark` 时推进，防御云端时钟异常回退。因 `gt` 过滤已保证拉取行 > 水位，功能等价，属防御性差异。
- **建议**：加 `if (wm > watermark) writeWatermark(...)`。

### 🟢 G2. `hasAnyData` / cache 的 `clearAll` 为死代码

- **位置**：`src/api/web/cache.ts`（`hasAnyData` 约 164 行、`clearAll` 约 180 行）
- **问题**：`hasAnyData` 注释称「供启动同步判断首次 vs 增量」，但 `sync.ts` 实际用 localStorage 水位判断，未调用；cache 的 `clearAll` 也未被任何模块使用（注意 `PrintSettingsDialog` 的 `clearAll` 是本地重名函数，非 cache.ts）。
- **建议**：删除或接入真实用途。

### 🟢 G3. 整表读入再内存过滤的 O(n) 开销

- **位置**：`src/api/web/cache.ts:96-107`（upsert 整表读回）、`src/api/web/crud.ts:100-104`（webGetById）、`crud.ts:155-163`（webQueryWhere）
- **问题**：单行写透 / 单行读取均整表读入 + 内存遍历 + 整表写回。每表数千行内可接受；数据量增大后（库存汇总、出入库流水）建议以 id 建索引或按业务分片。
- **建议**：当前可接受，0.2.2 可评估 IndexedDB 索引（`index` on id）。

### 🟢 G4. `webGetById` 缓存缺行返回 null 不回源

- **位置**：`src/api/web/crud.ts:100-104`
- **问题**：本地已同步但缺某行（其他端新增、尚未增量拉到）时返回 null。当前仅用于编辑前取旧值做日志摘要、删除前取名称，风险可控；若未来用于存在性校验需注意离线/未同步下会误判「不存在」。
- **建议**：在调用方明确「本地库即当前视图」语义；如需云端确认走 `webGetById` 直连变体。

### 🟢 G5. 登录/启动同步 fire-and-forget 的空返回竞态

- **位置**：`src/composables/useAuthSession.ts`（init/login 触发 `webSyncFromSupabase().catch(() => {})`）
- **问题**：同步失败静默吞掉；`init` 同步进行中用户再 `login` 时，`isSyncing` 使 login 同步返回空统计（Settings 手动同步也可能显示「同步完成 0 条」）。
- **建议**：`webSyncFromSupabase` 在 isSyncing 时返回既有同步的 Promise（共享），而非空结果；或登录分支等待/提示。

## 三、缓存一致性核验

### 3.1 写透覆盖清单（业务表写路径 → 是否写透）

| 写路径 | 云端操作 | 写透本地 | 位置 |
|---|---|---|---|
| `webAdd` | insert | ✅ `upsertTableRows` | `crud.ts:122` |
| `webUpdate` | upsert | ✅ `upsertTableRows` | `crud.ts:133` |
| `webDelete` | delete | ✅ `deleteTableRow` | `crud.ts:142` |
| `webDeleteWhere` | delete | ✅ `removeRowsWhere` | `crud.ts:151` |
| `webRestoreBackup` | 分批 upsert | ✅ `upsertTableRows` | `backup.ts:68` |
| `webApplyAgentChanges` add/update | upsert | ✅ `upsertTableRows` | `agent.ts:249` |
| `webApplyAgentChanges` delete | delete | ✅ `deleteTableRow` | `agent.ts:254` |
| `importXlsxRows` | 逐行 upsert | ✅（走 webUpdate） | `excel.ts:123` |
| `createWebApi.add/update/remove` | 走 webAdd/Update/Delete | ✅（透传） | `index.ts:88-139` |

**结论：`webTableEn` 内 31 张业务表全部写路径均已写透，无遗漏。**

### 3.2 直连写点清单（绕过写透，均为允许例外）

| 位置 | 目标表 | 说明 |
|---|---|---|
| `crud.ts:233` | `operation_log` | 操作日志直连直写（不在业务表同步范围） |
| `index.ts:925` | `operation_log` | 浏览器分支清空日志 `delete().neq('id', 0)` |
| `attachments.ts:63` | `attachments_meta` | 附件元数据 upsert，未写透（与桌面端「附件索引单独合并」语义一致） |
| `attachments.ts:139` | `attachments_meta` | 附件元数据 delete |
| `attachments.ts:144` | `attachments_meta` | 附件元数据 update |
| `crud.ts:55` | `next_id` RPC | ID 生成（R1） |

### 3.3 读路径清单（确认读本地）

| 读接口 | 数据源 | 位置 |
|---|---|---|
| `webGetAll` | `getTableRows`（IndexedDB） | `crud.ts:94-97` |
| `webGetById` | `getTableRows` 内存过滤 | `crud.ts:100-104` |
| `webQueryWhere` | `getTableRows` 内存过滤 | `crud.ts:155-163` |
| `webCalculateStock` | `webGetAll`×3 | `stock.ts:82-86` |
| `exportGroupXlsx` | `webGetAll` | `excel.ts:52-54` |
| `webBuildBusinessContext` | `webGetAll` | `agent.ts:103-123` |
| `webExportBackup` | `webGetAll` | `backup.ts:18` |

**结论：所有业务读取一律走本地持库，不回源 Supabase，符合「本地只读 + 云端真源」设计。**

## 四、水位同步正确性

- ✅ **增量口径**：`gt('updated_at', 水位)`，严格大于，与四端一致。
- ✅ **空拉取不推进水位**：增量 rows 为空返回 `watermark: null`，不写水位（`sync.ts:88`）。
- ✅ **整轮成功后统一推进水位**：`watermarks` 收集后统一写（`sync.ts:127`），中途失败重试不会漏拉。
- ✅ **空表全量水位**：`EPOCH = 1970-01-01T00:00:00.000Z`，与移动端 `_kEmptyTableWatermark` 一致。
- ⚠️ **删除对账限制**（已知、与四端一致）：增量 `updated_at` 感知不到云端删除，需 force 全量整表替换对账；Settings 手动同步已用 `force: true`（`Settings.vue:handleWebSync`），登录/启动为增量。**四端删除对账的日常触发入口在 桌面 Web 端仅有 Settings 手动同步**，建议在 0.2.2 增加定期/前台对账策略（见计划书）。

## 五、并发与跨端一致性

- ✅ **isSyncing 单例**：模块级 `let isSyncing`（`sync.ts:21,101`）防同 tab 重复同步。
- ✅ **登录 vs 启动同步串行**：`init` 只执行一次（`useAuthSession.ts`），login 触发走 `isSyncing` 兜底（见 G5）。
- ⚠️ **多 tab / 多设备**：各 tab 各自 `isSyncing` 与 IndexedDB；写冲突由云端 `updated_at` last-write-wins 收敛；桌面 Web 端不做跨 tab 广播（移动端（APK）/移动 Web 端（PWA）/桌面端（Tauri）单进程无此问题）。
- ✅ **与移动端（APK）/移动 Web 端（PWA）的 `db_service_web.dart` / `sync_service.dart` 语义对齐**：水位 key（`last_sync_at:<en>`）、updated_at 口径、空表水位、整轮推进、删除对账限制全部一致。
- ✅ **与桌面端 `sync_cmds.rs` 语义对齐**：桌面端本地 SQLite 为真源 + `pull_table(updated_after)`；桌面 Web 端本地持库 + `webSyncFromSupabase`，读取语义一致。
- ⚠️ **差异点**：桌面 Web 端同步前无本地备份（R4）、水位推进无「仅大于」保护（G1）。

## 六、安全与性能

- **安全**：
  - IndexedDB 存整表业务数据（员工内部工具，可接受）；localStorage 存水位与设置，无 token。
  - 登出保留本地持库（离线只读，与移动端（APK）B1 一致）。
  - ⚠️ **R2：agent apiKey 明文落 localStorage**（需优先处理）。
  - 附件二进制不缓存（保持直连）。
- **性能**：
  - 首次全量同步 31 表 `select('*')` 无分页（数千行/表量级，可接受）。
  - `mold:data-synced` 触发 8 列表页 + GlobalSearch 并发 `loadData`（读 IndexedDB 内存数据，快速；同表重复读取有轻微冗余，G3）。
  - IndexedDB 整表读入内存，单行写透 O(n) 复制（G3）。

## 七、改进建议汇总（对应 0.2.2 计划书）

1. **R1（阻断）**：修复 `webNextId` 读取 `.rpc()` 的 `data` 字段；核对四端 next_id 入参口径（seq 名 / 前缀）。
2. **R2**：agent apiKey 加密/移出 localStorage。
3. **R3**：恢复备份的 updated_at 语义与水位推进策略。
4. **R4**：force 全量同步前本地快照。
5. **G1–G5**：水位推进保护、死代码清理、IndexedDB 索引、getById 边界文档、isSyncing 共享 Promise。

## 八、与全项目 review（docs/code-review-2026-08-24.md）的关系

- 全项目 review 覆盖 4 端历史问题（删除不级联、RLS、next_id 竞态、备份脚本注入、Flutter 密钥、Web AI 失忆等 7 个🔴）。
- 本报告聚焦本次缓存/发版改动，新增发现 **R1（webNextId 返回处理，为 桌面 Web 端新增功能的独立阻断项）** 与 **R2（agent apiKey 明文）**。
- 两报告合并不重复：0.2.2 计划书将合并两者的 P0/P1/P2 修复项。
