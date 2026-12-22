# 螺丝管理（原模具管理）桌面端与移动端架构与数据保障手册

> **⚠️ 桌面端已去网络化（2026-11-24）**：本文档中关于 Supabase 云端同步、WebDAV、outbox、
> 云端取号（next_id）的桌面端描述已失效——桌面端现为**纯本地单机版**（本机 SQLite 唯一真源，
> 无登录、无同步、无自动更新；业务 ID 本机序号顺延；AI 会话/知识库存本机）。
> 下文历史章节仅作移动端与架构沿革参考。

> **本文档目的**：完整记录桌面端与移动端（PC 桌面 + 移动端）的架构、数据流、备份策略、ID 生成机制、
> 同步时序与已知坑位，防止 AI 协作中因上下文丢失导致前后行为不一致。
> **任何改动涉及同步/ID/备份时，请先阅读本文档。**

- 最后更新：2026-09-03（移动端技术栈变更，见下）
- 项目根：`c:/Users/Administrator/mold-management`
- 桌面端（Tauri Windows EXE）：Tauri 2 + Vue 3（`src/`、`src-tauri/`）
- 移动端（2026-09-03 起）：移动 Web PWA + Tauri Android App，均为 `mobile-web/`（Vue3）+
  `mobile-web/src-tauri/`；**Flutter（原 `mold_mobile/`）已退役并删除**，Cloudflare Worker 部署文件
  移入 `mobile-web/worker/`（移动端现行权威文档：`docs/mobile-stack-2026-09-03.md`）
- 云端：Supabase（PostgreSQL + PostgREST），项目 ref `xdujtbamwdvayishwzqi`

> 本文正文中涉及「移动端=Flutter/IndexedDB/supabase_client.dart」的旧描述，除历史版本说明外均已过期，
> 对应实现现位于 `mobile-web/src/api/*`（`sync.ts`/`crud.ts`/`cache.ts`/`supabaseClient.ts`）。

---

## 1. 总体架构

```
                    ┌──────────────────────────────────────────────┐
                    │               Supabase 云端（真源）            │
                    │  业务表 x33 + id_sequences + next_id(RPC)    │
                    └──────────────┬───────────────┬───────────────┘
                                   │ REST/PgREST   │ REST/PgREST
                    ┌──────────────┴──────┐  ┌─────┴───────────────┐
                    │    桌面端（Tauri Windows EXE）         │  │     移动端 Flutter   │
                    │  SQLite mold-data.db│  │ SQLite mold-data.db  │
                    │  WebDAV 快照        │  │ backups/ 本地备份    │
                    │  ZIP 自动备份       │  │                      │
                    └─────────────────────┘  └──────────────────────┘
```

- **云端（Supabase）是唯一真源**，桌面端与移动端都维护一份本地 SQLite 副本。
- **同步方向**：云端 → 本地（整表替换）；本地录入 → 云端（upsert / 增量 push）。
- **ID 分配**：优先云端 `next_id` RPC（跨端全局唯一），失败回退本地序号。

---

## 2. 数据表与 ID 序列映射

### 2.1 中文表名 ↔ 英文表名 ↔ 序列名 ↔ ID 前缀

| 中文表名（本地） | 英文表名（云端） | 序列名（next_id） | ID 前缀 |
|---|---|---|---|
| 螺丝规格表 | `screw_spec` | `screw_spec` | LS |
| 冲头信息表 | `punch_info` | `punch` | CT |
| 冲头入库记录 | `punch_in` | `punch_in` | CG |
| 冲头领用记录 | `punch_out` | `punch_out` | CL |
| 冲头-螺丝规格关联 | `punch_screw_rel` | `punch_screw_rel` | GL |
| 冲头库存汇总 | `punch_stock` | —（重算生成） | — |
| 牙板信息表 | `die_info` | `die` | YB |
| 牙板入库记录 | `die_in` | `die_in` | YG |
| 牙板领用记录 | `die_out` | `die_out` | YL |
| 牙板-螺丝规格关联 | `die_screw_rel` | `die_screw_rel` | YL |
| 牙板库存汇总 | `die_stock` | —（重算生成） | — |
| 皮带信息表 | `belt_info` | `belt` | PD |
| 皮带入库记录 | `belt_in` | `belt_in` | PG |
| 皮带使用记录 | `belt_usage` | `belt_usage` | PS |
| 皮带库存汇总 | `belt_stock` | — | — |
| 主模具信息表 | `main_mold_info` | `main_mold` | ZM |
| 主模具入库记录 | `main_mold_in` | `main_mold_in` | ZG |
| 主模具使用记录 | `main_mold_usage` | `main_mold_usage` | ZS |
| 主模具-线材关联 | `main_mold_wire_rel` | `main_mold_wire_rel` | ZL |
| 主模具库存汇总 | `main_mold_stock` | — | — |
| 剪刀信息表 | `scissor_info` | `scissor` | JD |
| 剪刀入库记录 | `scissor_in` | `scissor_in` | JG |
| 剪刀使用记录 | `scissor_usage` | `scissor_usage` | JS |
| 剪刀-线材关联 | `scissor_wire_rel` | `scissor_wire_rel` | JL |
| 剪刀库存汇总 | `scissor_stock` | — | — |
| 上冲信息表 | `upper_punch_info` | `upper_punch` | SC |
| 上冲入库记录 | `upper_punch_in` | `upper_punch_in` | SG |
| 上冲使用记录 | `upper_punch_usage` | `upper_punch_usage` | SS |
| 上冲-线材关联 | `upper_punch_wire_rel` | `upper_punch_wire_rel` | SL |
| 上冲库存汇总 | `upper_punch_stock` | — | — |
| AI 会话消息 | `agent_chat_messages` | `agent_chat` | CH |
| AI 知识库 | `agent_knowledge` | — | — |
| AI 记忆 | `agent_memory` | — | — |

**映射代码位置**：
- 桌面端（Tauri Windows EXE）：`src-tauri/src/supabase.rs` → `table_name_en()`（中文→英文）、`sheet_seq()`（中文→序列+前缀）
- 移动端：`mold_mobile/lib/services/supabase_client.dart` → `kTableEn`（中文→英文）、各 entry_service 的 `_relSeqName`
- 云端：`supabase/schema.sql` → `next_id` 函数内的 CASE 映射

> ⚠️ **改表名/序列名时必须三处同步改**（schema.sql、supabase.rs、移动端），否则 ID 生成错乱。

### 2.2 历史遗留的冗余序列（勿删除）

云端 `id_sequences` 中存在历史冗余序列：
- `screw`（LS，47）与 `screw_spec`（LS，49）并存 → **使用 `screw_spec`**
- `punch_rel`（GL，57）与 `punch_screw_rel`（GL，58）并存 → **使用 `punch_screw_rel`**
- `die_rel`（YL，23）与 `die_screw_rel`（YL，24）并存 → **使用 `die_screw_rel`**

**桌面端与移动端均只使用右列（正确序列）**。冗余序列无调用方，保留以免影响历史数据。

---

## 3. ID 生成机制（核心！历史事故点）

### 3.1 云端 `next_id` RPC（自愈版）

`supabase/schema.sql` 中的 `public.next_id(p_seq, p_prefix)`：

```sql
-- 关键逻辑：
-- 1. 初始化 id_sequences 行（不存在则建）
-- 2. 读取当前 next_num
-- 3. 自愈：若有对应业务表，把 target 推进到 max(序列值, 表最大序号+1)
-- 4. next_num = target，再 +1 返回 target（即 next_id 返回「更新前的 next_num」）
```

- **自愈原理**：每次分配前查询业务表已用最大序号，保证返回号 > 已存在号。
- **返回值语义**：返回的 id 数值 = **更新前**的 `next_num`。
  例：`next_num=49` → 执行 `set next_num=50` → 返回 `49` → `LS0049`。
- **务必注意**：要把表最大序号推送到「表最大 + 1」，序列应设为「表最大 + 1」（返回时 +1 前就是它）。

### 3.2 桌面端与移动端 ID 获取顺序

- **移动端**：优先调云端 `next_id` RPC → 失败回退本地 `generateSeqId`（本地表最大值+1）
  - 位置：`screw_spec_entry_service.dart` / `punch_entry_service.dart` / `die_entry_service.dart` / `generic_entry_service.dart`
- **桌面端（Tauri Windows EXE）**：`add_row_inner` 优先调云端 `next_id_for_sheet` → 失败回退本地 `generate_id`（本地表最大值+1）
  - 位置：`src-tauri/src/excel.rs` `add_row_inner()`

### 3.3 ⚠️ 2026-08-15 事故（已修复）——「新建螺丝数量不增反减」

**现象**：点击新建螺丝，列表总数不增加；删除新增那条后数量反而 -1；重复可复现。

**根因**：
1. 云端 `id_sequences` 序列严重落后于业务表实际数据（如螺丝序列停在 4，表已有 LS0004~LS0046）。
2. `next_id` 返回**早已存在的旧号**（如 LS0003）。
3. 桌面端与移动端写入都走 **upsert 覆盖**语义（移动端 `INSERT OR REPLACE` / PostgREST `ON CONFLICT`，桌面端（Tauri Windows EXE） `merge-duplicates`），主键冲突时**静默覆盖**旧记录而不是失败。
4. 新建 → 覆盖旧记录 → 总数不变；删除 → 删掉被覆盖的旧记录 → 总数 -1。

**数据恢复**：从 `tool/remote.db`（WebDAV 快照）找回被覆盖删除的 LS0001/LS0002/LS0003 三条及 4 条关联。

**已修复**：
- 云端 `next_id` 改为**自愈版**（分配前对齐业务表最大 id）。
- 云端序列执行 `scripts/fix_id_sequences.sql` 一次性对齐。
- 桌面端（Tauri Windows EXE） `add_row_inner` 优先云端 next_id。

**教训**：ID 冲突不应靠「失败」，而应靠「永不冲突」。序列必须与业务表数据对齐。

### 3.4 同 id 不覆盖（2026-08-16 新增，双保险第二层）

**新增场景必须「冲突即失败」，不能静默覆盖**（备份只是事后补救，写入层就要挡住）：

| 层 | 新增（add） | 编辑（update） | 同步替换 / 库存重算 |
|---|---|---|---|
| 移动端云端 | `.insert()`（409 抛错） | `.upsert()`（覆盖） | `.upsert()`（覆盖） |
| 移动端本地 | `insertRow(strict: true)` 先查重 | `INSERT OR REPLACE` | `INSERT OR REPLACE` |
| 桌面端（Tauri Windows EXE）云端 | `push_insert()`（409 报错） | `push_row()` merge-duplicates | `push_row()` |
| 桌面端（Tauri Windows EXE）本地 | `insert_row_strict()` 先查重 | `update_row()` | `insert_row()` |

- **云端主键冲突**：PostgREST 纯 POST 返回 409 / SQL `23505 duplicate key`，不覆盖。
- **本地查重**：新增前 `rowById` / `SELECT COUNT` 检查同 id，存在则抛「已存在相同 ID」。
- **移动端代码**：`SupabaseClient.upsertRow(..., insert:)`、`DbService.insertRow(..., strict:)`，
  各 entry service 的 `saveXxx`/`addXxxIn`/`addXxxOut` 按 `isEdit` 传 `insert: !isEdit`、`strict: !isEdit`。
- **桌面端（Tauri Windows EXE）代码**：`supabase.rs` `push_insert()`（add 走纯插入）、`db.rs` `insert_row_strict()`。
- **AI 变更执行器**：`agent_change_executor.dart` 的 `add` 也用 insert+strict。

**注意**：库存汇总表（`*_stock`）是聚合结果，必须覆盖（`_refreshStock`/`_upsertStockName` 保持 upsert），不属于新增。

---

## 4. 备份策略（双保险）

### 4.1 各层备份现状

| 层级 | 桌面端（Tauri Windows EXE） | 移动端 | 云端 |
|---|---|---|---|
| 本地数据库 | SQLite `mold-data.db` | SQLite `mold-data.db`（App 文档目录） | PostgreSQL |
| 自动备份 | ✅ ZIP 备份（启动/退出/WebDAV 恢复/AI 变更/Excel 导入前） | ✅ 同步前自动备份到 `backups/`（保留10份） | ✅ 快照脚本 |
| 云端快照 | ✅ WebDAV `mold-management.moldpkg`（内容寻址+ETag） | — | ✅ `scripts/backup_supabase.py` |
| 手动备份 | ✅ 设置页「手动备份」 | — | `python scripts/backup_supabase.py` |

### 4.2 桌面端（Tauri Windows EXE）备份（`src-tauri/src/backup.rs` + `lib.rs`）

- **ZIP 备份**：`mold-data.db` + 附件 + `backup-manifest.json`，含 SHA256 校验。
- **自动触发点**：应用启动/退出、WebDAV 恢复前、Excel 导入前、AI 变更前、**云端同步前**（2026-08-15 新增）。
- **备份目录**：`get_backup_dir_for_file()`（用户配置或数据文件旁的 `backups/`）。
- **清理**：`cleanup_old_backups()` 保留最近 `config.backup_count` 份，锁定备份不删。
- **WebDAV 快照**：`webdav_sync.rs`，三分量（config/document/attachments）内容寻址存储，ETag 冲突检测（`WEBDAV_CONFLICT`）。

### 4.3 移动端备份（2026-08-15 新增）

- `DbService.backupLocalDb({keep: 10})`：同步前把当前 `mold-data.db` 复制到 `App文档目录/backups/mold-data-<时间戳>.db`。
- 触发点：`SyncService.syncFromSupabase()` 在整表替换前调用。
- 恢复方式：从备份目录把对应 `.db` 文件复制回 `mold-data.db` 并重启 App（手动操作，文档记录即可）。

### 4.4 云端快照（`scripts/backup_supabase.py`，2026-08-15 新增）

```bash
# 导出全部业务表为 JSON 快照（存 data/backups/supabase/<时间戳>/）
python scripts/backup_supabase.py
python scripts/backup_supabase.py --keep 30

# 从快照恢复云端（谨慎，需输入 YES 确认）
python scripts/backup_supabase.py --restore data/backups/supabase/20260815_233656
```

**恢复后必须执行**：
```bash
python scripts/supabase_mgmt.py exec scripts/fix_id_sequences.sql
```

### 4.5 序列对齐脚本（`scripts/fix_id_sequences.sql`）

一键把云端所有序列对齐到对应业务表最大序号+1。适用：快照恢复后、手工导入后、出现「覆盖」类问题时。

---

## 5. 同步机制

> **2026-08-16 起改为增量同步**（schema v2）。核心前提：云端业务表已部署
> `updated_at` 自动更新触发器（`supabase/migrate_incremental_sync.sql`），
> 任何写入（PC 推送 / 移动端推送 / 直接 SQL）都会自动刷新 `updated_at`，
> 增量拉取（`updated_at > 水位`）才不会漏行。

### 5.1 云端 schema v2（增量同步基石）

- 所有带 `updated_at` 的业务表新增 `BEFORE UPDATE` 触发器（`set_updated_at()`）。
- 迁移脚本 `supabase/migrate_incremental_sync.sql`：建触发器 + **存量行 updated_at 重置为 now()**。
- `supabase/schema.sql` 已含同样的触发器逻辑，新库直接建表即带。

### 5.2 桌面端（Tauri Windows EXE）（`src-tauri/src/supabase.rs` + `lib.rs`）

- **增量拉取** `sync_from_cloud`（启动自动同步调用）：
  - 无水位（首次）→ `pull_table(sheet, None)` 全量拉取 + 记录水位 `last_sync_at`（meta 表）。
  - 有水位 → 每表拉 `updated_at > 水位` 的行 → `upsert_rows` 按 id 覆盖合并 → 水位推进到本次最新 `updated_at`。
  - **删除很少见**：增量不感知云端已删行；删除靠手动「拉取云端到本地」全量按钮（`pull_supabase_now`）收敛。
- **手动全量** `pull_supabase_now`：遍历全部表 → `pull_table(sheet_name, None)` → `db::replace_all` 整表替换本地。同步前先 `do_backup`。
- **推送** `push_change`/`push_row`：本地改动写成功后推送云端（`merge-duplicates` 覆盖，payload 不带 `updated_at`，由云端触发器刷新）。
- **推送失败重试**：云端推送失败入 outbox 表（`src-tauri/src/outbox.rs`），启动自动重放 + 设置页「补推待同步」按钮。
- **启动自动同步**：`RunEvent::Ready` 延迟 2 秒异步执行——先重放 outbox，确认无未同步改动（pending==0）才增量拉取，防覆盖本地未同步内容。
- AI 会话/记忆/知识库：Agent 相关走云端优先（`agent_conversation_store` 等）。

### 5.3 移动端（`SyncService.syncFromSupabase`）

- **增量优先**：
  - 无水位（首次）→ `pullTable` 全量拉取 → `importSupabaseData` 整表替换。
  - 有水位 → 每表 `pullTable(since: watermark)` 增量拉取 → `upsertRows` 按 id 覆盖合并 → 水位推进。
  - 水位存 SharedPreferences `last_sync_at`。
- **同步前先 `backupLocalDb()`**（2026-08-15 起）。
- 录入/编辑：`upsertRow`（云端 upsert）→ 成功后本地 `insertRow`（`INSERT OR REPLACE`）。
- 数据版本号 `dataVersion` 自增触发各页面刷新。

### 5.4 同步一致性注意

- **云端永远是真源**。增量同步是「云端新增/修改 → 本地合并」，不做删除对账；
  云端已删的行由手动全量拉取收敛。
- **任何对云端数据的批量操作前，必须先在 桌面端（Tauri Windows EXE）或云端做备份**。

---

## 6. 关键代码索引

| 功能 | 桌面端（Tauri Windows EXE） | 移动端 |
|---|---|---|
| 本地 SQLite 读写 | `src-tauri/src/db.rs` | `mold_mobile/lib/data/db_service.dart` |
| 业务表定义 | `src-tauri/src/excel.rs` `SHEETS` | `mold_mobile/lib/core/constants.dart` `Tables.all` |
| 表名映射 | `supabase.rs` `table_name_en()` | `supabase_client.dart` `kTableEn` |
| 序列映射 | `supabase.rs` `sheet_seq()` | entry_service 的 `_relSeqName` |
| 新建/编辑 | `excel.rs` `add_row_inner` | `*_entry_service.dart` |
| 云端拉取 | `supabase.rs` `pull_table` | `supabase_client.dart` `pullTable` |
| 同步编排 | `lib.rs` `pull_supabase_now` | `sync_service.dart` `syncFromSupabase` |
| 备份 | `backup.rs` + `lib.rs` `do_backup` | `db_service.dart` `backupLocalDb` |
| WebDAV | `webdav_sync.rs` | — |
| 云端 schema | `supabase/schema.sql` | — |
| 云端备份 | `scripts/backup_supabase.py` | — |
| 序列对齐 | `scripts/fix_id_sequences.sql` | — |

---

## 7. 发布流程

### 7.1 移动端发布（版本号 `mold_mobile/pubspec.yaml`）

```bash
# 打包（必须走脚本，注入 Supabase 配置！直接 flutter build 会缺 dart-define 导致云端不可用）
cd mold_mobile
powershell -ExecutionPolicy Bypass -File build_apk.ps1 -Target arm64

# 发布（删除旧 release + 重建 tag）
gh release delete vX.Y.Z --yes --cleanup-tag
git tag -a vX.Y.Z -m 'vX.Y.Z'
git push origin vX.Y.Z
gh release create vX.Y.Z dist-apk/mold-management-arm64.apk --title 'vX.Y.Z' --notes '...'
```

> ⚠️ **血泪教训（2026-08-15）**：必须用 `build_apk.ps1`（从 `.dev` 注入 `SUPABASE_URL`/`SUPABASE_KEY`）。
> 直接 `flutter build` 会导致 APK 内云端地址为空，App 报「没有路径 rest/v1/xxx」。

### 7.2 桌面端（Tauri Windows EXE）发布

```bash
cd src-tauri
cargo build --release
# 产物 target/release/mold-management.exe，复制安装包到桌面等
```

---

## 8. 运维与排查清单

### 8.1 新建记录「数量不增/覆盖旧数据」

1. 先查云端序列是否落后：
   ```bash
   python scripts/supabase_mgmt.py query 'SELECT * FROM public.id_sequences ORDER BY seq_name'
   ```
2. 对比业务表最大 id：
   ```bash
   python scripts/supabase_mgmt.py query 'SELECT MAX(id) FROM public.screw_spec'
   ```
3. 落后则执行 `python scripts/supabase_mgmt.py exec scripts/fix_id_sequences.sql`。
4. 检查 `next_id` 函数是否自愈版（schema.sql 含 CASE 映射对齐逻辑）。

### 8.2 移动端「没有路径 rest/v1/xxx」

- 说明 APK 打包时没注入 Supabase 配置 → 用 `build_apk.ps1` 重新打包。

### 8.3 需要回滚云端数据

1. `python scripts/backup_supabase.py --restore data/backups/supabase/<快照目录>`
2. `python scripts/supabase_mgmt.py exec scripts/fix_id_sequences.sql`
3. 桌面端与移动端重新同步。

### 8.4 AI 会话「新建黑屏」（v0.1.5 已修）

- 根因：新建会话时先 `await` 持久化再切 UI，持久化异常导致 UI 卡死。
- 修复：先同步切 UI 再异步持久化；越界防护；异步异常捕获。

### 8.5 日志 `PGRST303 JWT issued at future`（无害，已知）

- **现象**：`error.log` 偶发出现 `PostgrestException(message: JWT issued at future, code: PGRST303)`，但使用/同步正常。
- **根因**：设备本地系统时间比 Supabase 服务器快。移动端注入的是 `SUPABASE_SECRET_KEY`（`sb_secret_`，service_role JWT），JWT 的 `iat` 用设备本地时间生成；设备时间超前时服务端认为 JWT 尚未生效，临时拒绝请求。属于**偶发**（时间偏差超容差时触发）。
- **处置**：开启设备「自动日期时间」并从网络校准；App 侧已在 `sync_service.dart` 对 PGRST303 自动等待 3 秒重试一次。
- **注意**：这是 service_role JWT 特有校验，改用 anon key（`sb_publishable_`）不会缓解（anon 也是 JWT），关键仍是设备时间准确。

---

## 9. 版本历史（关键修复记录）

| 版本 | 日期 | 内容 |
|---|---|---|
| 0.1.2 | 2026-08 | 发布 |
| 0.1.3 | 2026-08 | 发布；App 更名「螺丝管理」 |
| 0.1.4 | 2026-08 | AI 图片输入、编辑重发修复、桌面 key 内置、冲头主键迁移 |
| 0.1.5 | 2026-08-15 | AI 会话新建黑屏修复、错误日志查看/复制 |
| — | 2026-08-15 | **云端 next_id 自愈 + 数据恢复（LS0001-3）** |
| — | 2026-08-15 | **桌面端（Tauri Windows EXE）新建优先云端 ID；桌面端与移动端同步前备份；云端快照脚本** |
| — | 2026-08-16 | **同 id 不覆盖：新增用纯 INSERT + 本地查重（见 3.4）** |

---

## 10. 协作约定（防止 AI 上下文丢失）

1. **改 ID/序列/表名**：schema.sql + supabase.rs + 移动端三处同步，见第 2、3 节。
2. **任何影响云端数据的操作前**：先备份（桌面端（Tauri Windows EXE） `do_backup` 或 `backup_supabase.py`）。
3. **移动端打包必须用 `build_apk.ps1`**，不能直接 `flutter build`。
4. **发布版本**：先改 pubspec 版本号 → 打包 → 删旧 release → 建新 release → 推送。
5. **恢复数据后必做**：`fix_id_sequences.sql` 对齐序列。
6. **本文档随代码一起维护**，大改动后更新「版本历史」。
