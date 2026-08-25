# 模具管理系统 — 全项目代码审查报告

- **生成日期**：2026-08-24
- **审查范围**：四端（桌面端（Tauri Windows EXE）/ 桌面 Web 端（Vue PC Web，cyweb.thefish.icu）/ 移动端（Flutter APK）/ 移动 Web 端（Flutter PWA，cy.thefish.icu））+ Supabase 云端 + 运维脚本
- **方法**：4 个只读探索子代理并行（覆盖 `src/`、`src-tauri/src` + `core/src`、`mold_mobile/lib`、`supabase` + `scripts`），跨端一致性对照。
- **说明**：行号基于当前源码静态分析，可能随后续改动偏移；安全项（🔒）请优先处理。

## 总体结论

工程质量整体较高（事务原子化、SQL 参数化、跨端列定义对齐良好、Rust 命令路径无 `.unwrap()` panic、无索引越界）。但存在 **7 类阻断级问题**，其中「删除不级联清理 / 附件路径穿越 / 备份脚本注入 / Flutter 密钥明文 / RLS 全表开放 / next_id 并发竞态」属安全或数据破坏级，需尽快修复；「桌面 Web 端 AI 对话失忆」为功能性阻断。

### 发现统计

| 端 | 文件数 | 🔴 阻断 | 🟡 风险 | 🟢 改进 |
|---|---|---|---|---|
| 桌面 Web 端 Vue 前端 (`src/`) | 73 | 4 | 8 | 7 |
| Rust 后端 (`src-tauri/src` + `core/src`) | — | 3 | 7 | 5 |
| 移动端（Flutter） (`mold_mobile/lib`) | 80 | 2 | 7 | 7 |
| SQL + 运维脚本 (`supabase` + `scripts`) | — | 4 | 8 | 8 |

---

## 一、必须立即修复（🔴 阻断级）

### 1. 删除主记录不级联清理 → 孤儿数据 + 库存污染 + 附件泄漏（跨端一致缺陷）
- **后端 R**：`src-tauri/src/records.rs:110-117` 与 `excel.rs:1057-1088` 的 `delete_record`/`delete_row` 只删本表一行，未删关联表（如 `冲头-螺丝规格关联`）、入库/领用记录、库存汇总行；下次 `calculate_stock` 重算前 `get_all(库存汇总)` 会返回指向已删冲头的孤儿行，污染库存。
- **前端 V**：`Punch.vue:615-626` `handleDelete` 只调 `punchApi.remove(row.id)`，未清 `punchLinkApi/punchOrderApi/punchUseApi`；`Die.vue:613` 同理（对照 `ScrewSpec.vue:849-851` 有清关联表，行为不一致）。
- **附件漏删**：`src-tauri/src/records.rs:113-115` 与 `agent_exec.rs:548-553` 硬编码 `if sheet_name == "螺丝规格表"` 才删附件，冲头/牙板删除时其附件既不从 index 删、文件也不从磁盘删（磁盘泄漏 + 孤立附件）。
- **影响**：生产数据污染、磁盘泄漏、关联关系断裂。
- **建议**：后端 `delete_record` 实现级联（删关联表 + 出入库 + 库存汇总 + 附件），前端调用统一清理 API；取消「螺丝规格表」硬编码特例，按表元数据决定附件归属。

### 2. 附件路径 TOCTOU + 未校验写入（路径穿越风险）🔒
- `src-tauri/src/attachments.rs:208-218` `resolve_stored_path` 先 `root.join(relative_path)` 再 `canonicalize` 校验，校验与使用两次解析间存在 symlink 替换窗口；`download_to_local` (`:503-516`) 用未校验 `root.join(&attachment.relative_path)` 直接 `fs::write`。`relative_path` 来自云端/用户 index，极端情况可越界写盘。
- **建议**：对 `relative_path` 做字符白名单（`[A-Za-z0-9_-/]`）逐段校验后再拼接，消除 TOCTOU；`download_to_local` 写盘前复用校验后的 canonical 路径。

### 3. RLS 策略 `using(true)` 全表无条件开放（权限提升风险）🔒
- `supabase/rls_security.sql:51` 所有业务表 `for all to authenticated using(true) with check(true)`；`add_operation_log_table.sql:37,43,53` 对 `anon` 也 `using(true)` 开放 SELECT（与"不开启匿名登录"声明矛盾）。
- **影响**：登录用户可读写全量他人数据；`operation_log.user/platform` 由客户端 `with check(true)` 写入，可伪造审计字段。
- **建议**：按 `auth.uid()` 或组织维度收窄；`operation_log.user` 改由服务端触发器填充，移除客户端 `with check(true)`。

### 4. `next_id` 序列分配非原子 → 并发重复 ID / 静默覆盖 🔒
- `supabase/schema.sql:88-95` 先 `update set next_num=target` 再 `update set next_num+1 returning`，两步不在同一原子锁内，高并发两请求读到相同 `target` 生成相同 ID；结合 upsert 按主键覆盖，数据静默丢失。Rust 后端 `excel.rs:947` 断网回退本地 `generate_id` 也可能多端撞号（`excel.rs:447-451`）。
- **建议**：用单条 `UPDATE ... SET next_num = next_num + 1 WHERE ... RETURNING next_num`（原子自增），或 `SELECT ... FOR UPDATE` 行锁。

### 5. 备份恢复脚本手拼 SQL + 无事务整表 DELETE（注入/误删）🔒
- `scripts/backup_supabase.py:134,143` `restore()` 用 `'%s' % str(v)` 单引号转义拼接 `INSERT`，反斜杠/编码边界或非标量（jsonb）会报错或注入；`DELETE FROM` 前仅交互确认，无事务无回滚，误填路径即清空整表。
- **建议**：`restore` 包单事务 + `--dry-run`；改用参数化 / PostgREST 批量 upsert。

### 6. Flutter 密钥 / AI Key 明文落盘（本地存储泄露）🔒
- `mold_mobile/lib/services/sync_service.dart:118-130` 把 `credential.secretKey` 明文存入 SharedPreferences（`supabase_key`）；`agent_config.dart:343` 把含 `apiKey` 的配置 `jsonEncode` 写入 `agent.configs.v1`。APK 上可被 root / 备份提取。
- **建议**：区分「构建期只读 anon key」与「用户自定义凭据」；自定义 key 仅驻留内存或加密存储；配置序列化时脱敏 apiKey。

### 7. 桌面 Web 端 AI 对话丢失历史与页面上下文（功能阻断）
- `src/api/index.ts:841-848` Web 分支 `chat` 用 `history.map(...)` 但**未接收**调用方传入的 `history`/`pageContext`（调用方 `Agent.vue:754` 实参 `buildHistory(), pageContext.value` 被忽略）。桌面端（Tauri） `invoke('agent_chat', {...})` 正常。
- **影响**：桌面 Web 端 AI 每次对话「失忆」且无视页面联动。
- **建议**：Web `chat` 实现改为使用传入的 `history` 与 `pageContext`（或复用 `webAgentStream` 的上下文构造）。

---

## 二、高优先级风险（🟡 摘选）

- **跨端新增 id 不一致**：Vue `add` 不传 id，桌面 Web 端 `createApi.add` 主动补 `webNextIdForTable`，桌面端（Tauri）不补（靠 Rust 兜底）；断网时本地 `generate_id` 多端可能撞号。→ 统一 id 申请路径。
- **operation_log 字段口径**：Web `webLogOperation` 写字段需与 Rust `log.rs` + Supabase 表结构逐一比对，错误会被 try/catch 吞掉仅丢日志（非阻断）。
- **Web 备份/导入误报成功**：`DataBackup.vue:891` 在 `dataApi.exportPackage` 返回 `{success:false}`（Web 桩）后仍 `MessagePlugin.success('导出成功')`（`index.ts:430,600-606`）。
- **桌面 Web 端 compareExcel / analyzeExcel 为桩**，UI 不禁用按钮（`index.ts:865-866`、`Agent.vue:757-764`），用户误以为失败。
- **WASM/TS 库存字段名脆弱约定**：`safetyStock` vs `safety_stock` 多处字符串重复约定，无单一真相源（`excel.rs:1363-1367`、`stock.ts:47`）。
- **Rust `get_all` 按位置 map**：`db.rs:194-202` `SELECT *` 后按 SHEETS keys 位置映射，列序错位会静默串列。
- **Flutter 牙板主表 `die` 字段与关联表真源口径不一致**（`screw_spec_form_page.dart:245` vs 关联表），可能显示历史残留。
- **PWA 安装轮询 Timer 全局常驻不 cancel**（`pwa_install_service_web.dart:26-33`）；**PDF 预览 45s Timer 未持引用未 cancel**（`pdf_preview_web.dart:90`）。

---

## 三、改进建议（🟢 摘要）

- **Vue**：拆分 `DataBackup.vue`(1246 行)/`ScrewSpec.vue`；统一 delete 确认判定（用 `isUserCancellation`）；持久化 `useAuthSession.skipped` 到 sessionStorage；补齐 桌面 Web 端桩函数禁用态。
- **Rust**：字段名约定收为单一枚举（core 共享）；`replace_all` 库存汇总避免中间态空表；全局锁改按表锁缓解大导入阻塞；统一 SQL 转义风格（单/双引号混用，`db.rs:592` vs `db.rs:24-30`）。
- **Flutter**：集中本地存储键名常量；宽屏 `Wrap` 大列表改虚拟化；关联查询避免全表内存 Map；`FutureBuilder` future 缓存防止重复 IO。
- **SQL/脚本**：三处序列前缀定义（`schema.sql` / `fix_id_sequences.sql` / `migrate_to_supabase.py`）收敛为单一来源；关系表补外键 + `on delete`；运维脚本统一加 `--dry-run`/确认；`.dev` 读取封装 helper 并 `git check-ignore` 防误提交；脚本加 `curl.exe`/依赖存在性校验。

---

## 四、跨端一致性核验

- ✅ **列定义对齐良好**：移动端（Flutter）`constants.dart` 36 张表 key、云端 `schema.sql`(camelCase)、桌面 Web 端（Vue）`tableCatalog.ts`/`ScrewSpec.vue` 完全一致（含 `headSize`/`customerInventoryCode` 等新增列）。
- ✅ **表名映射 `kTableEn`** 与 PC `crud.ts` 对齐；中英文映射正确。
- ⚠️ **唯一口径隐患**：牙板主表 `die` 字段 vs 关联表真源（见 🟡）。

---

## 五、修复路线图建议

1. **P0（安全 / 数据破坏）**：#3 RLS 收窄、#4 next_id 原子化、#5 备份脚本事务化、#6 Flutter 密钥加密、#2 附件路径白名单 + canonical 校验。
2. **P1（数据正确性 / 功能）**：#1 删除级联清理（后端 + 前端统一）、#7 Web AI 上下文。
3. **P2（健壮性 / 体验）**：跨端 id 统一、Web 桩函数禁用态、误报成功修正、Timer 清理、大列表虚拟化。

> 四份分项审查（Vue / Rust / Flutter / SQL+脚本）的原始发现已并入本报告；如需任一项的修复 diff 或完整调用链，按编号提出即可。
