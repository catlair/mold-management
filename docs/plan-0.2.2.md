# v0.2.2 版本计划书

- **编制日期**：2026-08-24
- **版本基线**：v0.2.1（2026-08-23/24 已发版：自动更新、桌面 Web 端 上线、本地持库+同步缓存、下载按钮、CF 代理、updater 签名修复）
- **定位**：安全加固 + 数据正确性修复 + 缓存机制完善 + 体验优化
- **输入**：`docs/code-review-2026-08-24.md`（全项目四端审查，7 个🔴）、`docs/code-review-cache-sync-2026-08-24.md`（本次缓存/发版审查，1🔴+3🟡+5🟢）

## 一、版本目标

1. 消除已识别的安全与数据破坏级缺陷（P0）。
2. 修复数据正确性与功能阻断（P1，含桌面 Web 端新增记录阻断 R1）。
3. 完善 桌面 Web 端缓存与同步机制的健壮性（缓存专项）。
4. 清理体验与工程债（P2）。

## 二、范围分级

### P0（安全 / 数据破坏）——必须修复

| 编号 | 问题 | 方案 | 验收标准 |
|---|---|---|---|
| P0-1 | RLS `using(true)` 全表无条件开放（`supabase/rls_security.sql`、`add_operation_log_table.sql` 对 anon 开放） | 按 `auth.uid()` 收窄业务表策略；operation_log 的 user/platform 改服务端触发器填充，移除客户端 `with check(true)`；撤销 anon SELECT | 匿名会话无法读任何业务表；日志字段不可客户端伪造 |
| P0-2 | `next_id` 两步更新非原子 → 并发重复 ID（`supabase/schema.sql`） | 单条 `UPDATE ... SET next_num = next_num + 1 WHERE ... RETURNING` 原子自增（或 `SELECT ... FOR UPDATE`） | 并发压测无重复 ID |
| P0-3 | 备份恢复脚本手拼 SQL + 无事务 DELETE（`scripts/backup_supabase.py`） | 恢复包单事务 + `--dry-run`；改用参数化 / PostgREST 批量 upsert | `--dry-run` 不落库；误操作可回滚 |
| P0-4 | Flutter 密钥 / AI Key 明文落 SharedPreferences（`mold_mobile/lib/services/sync_service.dart`、`agent_config.dart`） | 自定义 key 仅驻留内存或加密存储；配置序列化脱敏 apiKey | 磁盘提取不到明文 key |
| P0-5 | 附件路径 TOCTOU / 未校验写入（`src-tauri/src/attachments.rs`） | relative_path 字符白名单逐段校验；`download_to_local` 复用校验后 canonical 路径 | 构造恶意 relative_path 无法越界写盘 |

### P1（数据正确性 / 功能阻断）

| 编号 | 问题 | 方案 | 验收标准 |
|---|---|---|---|
| P1-1 | **桌面 Web 端新增记录阻断（复合）**：① `webNextId` 把 supabase-js `.rpc()` 响应对象当字符串，恒返回 null（`crud.ts:53-61`）；② `TABLE_ID_SEQ` 的 seq 名/前缀与桌面端 `supabase.rs sheet_seq`（`screw_spec/LS`、`punch/CT`…）不一致（`screw_spec_seq/SCREW`…），修好解析后 id 口径仍错误 | 改 `const { data } = await getSupabase().rpc(...)`；`TABLE_ID_SEQ` 逐表对齐桌面端 `sheet_seq` 的 seq 名与前缀 | 桌面 Web 端新增/入库/领用全部成功；新 id 前缀与桌面端一致（`LS…`/`CT…`），跨端不撞号 |
| P1-2 | 删除主记录不级联清理（关联表/出入库/库存汇总/附件）——跨端一致缺陷（`records.rs`、`excel.rs`、`Punch.vue`/`Die.vue`） | 后端 `delete_record` 实现级联；前端统一清理 API；取消「螺丝规格表」附件硬编码特例 | 删除冲头/牙板后无孤儿关联/库存行/孤立附件 |
| P1-3 | 桌面 Web 端 AI 对话丢失 history/pageContext（`src/api/index.ts:841-848`） | 桌面 Web 端 `chat` 使用调用方传入的 history 与 pageContext | 桌面 Web 端 AI 连续对话有记忆且感知页面上下文 |
| P1-4 | 备份恢复统一 `updated_at=now` 覆盖语义（`src/api/web/backup.ts`，R3） | 恢复前二次确认；恢复后推进受影响表水位 | 恢复不产生重复增量拉取；文档提示覆盖语义 |

### 缓存机制专项（桌面 Web 端健壮性）

| 编号 | 问题 | 方案 | 验收标准 |
|---|---|---|---|
| C-1 | 增量感知不到云端删除，删除对账仅 Settings 手动 force 全量（四端共有限制） | 桌面 Web 端增加「前台可见时自动 force 全量对账」策略（如每 N 分钟/切回前台时，带 isSyncing 防并发）；桌面端/移动端同步补对账入口 | 其他端删除的行在本端自动消失 |
| C-2 | force 全量同步前无本地备份（R4） | 复用 `webExportBackup` JSON 快照写入 IndexedDB 备份 store | 误操作后可回滚本地持库 |
| C-3 | 水位推进缺「仅大于」保护（G1）；`hasAnyData`/`clearAll` 死代码（G2） | 水位 `>` 保护；删除或接入死代码 | 时钟异常不回退水位；无死代码 |
| C-4 | IndexedDB 整表读 O(n)（G3）；`webGetById` 缺行边界（G4） | 评估以 id 建索引；文档化「本地库即当前视图」语义 | 大数据量表写透/读取不显著卡顿 |
| C-5 | isSyncing 并发下登录/启动同步空返回（G5） | `webSyncFromSupabase` 在 isSyncing 时共享既有 Promise | 并发触发不产生「同步 0 条」误报 |

### P2（健壮性 / 体验 / 工程债）

| 编号 | 问题 | 方案 | 验收标准 |
|---|---|---|---|
| P2-1 | agent apiKey 明文 localStorage（R2，安全优先于体验但归此） | apiKey 移 sessionStorage 或 WebCrypto 加密；登出清除 | XSS 无法窃取 apiKey |
| P2-2 | 桌面 Web 端桩函数（compareExcel/analyzeExcel）不禁用按钮 → 误报 | 桩函数返回明确「不可用」并禁用对应 UI | 用户不会误以为功能失败 |
| P2-3 | Web 备份/导入误报成功（`DataBackup.vue:891`） | 校验返回 `{success}` 后按真实结果提示 | 失败不提示成功 |
| P2-4 | 跨端新增 id 统一：桌面 Web 端（Vue）`add` 不传 id 依赖 RPC（R1 相关） | 统一走 `webNextIdForTable`；断网本地回退与移动端一致 | 多端断网重连无撞号 |
| P2-5 | PWA 安装轮询 / PDF 预览 Timer 未 cancel（`pwa_install_service_web.dart`、`pdf_preview_web.dart`） | 持引用 + 卸载清理 | 组件卸载无泄漏 Timer |
| P2-6 | 大列表虚拟化、字段名单一真源（库存字段名 `safetyStock`/`safety_stock` 字符串约定）、拆分超大组件（`DataBackup.vue` 1246 行 / `ScrewSpec.vue`） | 视工作量分批 | 列表渲染流畅、字段名单一来源 |

## 三、非功能性要求

- 桌面端（Tauri Windows EXE）/移动端（Flutter APK）/移动 Web 端（Flutter PWA）在本版本保持既有架构不变，仅做 P0/P1 中跨端一致的修复。
- 桌面 Web 端缓存语义（本地持库 + 水位同步）四端对齐，改动时保持 `updated_at` 口径、水位 key、事件名兼容。
- 所有 P0 修复需回归验证；P1-1（webNextId）修复后需 桌面 Web 端实际新增一条记录验证。

## 四、发布流程（v0.2.2）

1. **代码**：按 P0 → P1 → 缓存专项 → P2 顺序实施，每项自测。
2. **构建**：
   - 桌面 EXE：`powershell -ExecutionPolicy Bypass -File build_desktop.ps1`（自动签名：`updater.key` + `updater.key.pass`）
   - 移动 APK：`powershell -ExecutionPolicy Bypass -File mold_mobile/build_apk.ps1`
   - PWA：`powershell -ExecutionPolicy Bypass -File mold_mobile/build_pwa.ps1 --release` + `npx wrangler deploy`（cy.thefish.icu）
   - 桌面 Web 端：`powershell -ExecutionPolicy Bypass -File scripts/deploy-web.ps1`（cyweb.thefish.icu）
3. **版本号**：桌面端（Tauri）/移动端（APK）/移动 Web 端（PWA）版本同步为 0.2.2；`src/utils/version.ts` FALLBACK_VERSION 同步。
4. **上传更新**：`scripts/publish-update.ps1 -Notes "<v0.2.2 更新说明>"`（上传 exe/apk + update.json/mobile.json，直链走 CF 代理）。
5. **验收**：四端新增/编辑/删除/同步/更新链路全回归；桌面 Web 端缓存写透与手动同步验证；P0 安全项专项验证。

## 五、风险与依赖

- R1（webNextId）修复需在 0.2.2 最早完成（P1-1），否则 桌面 Web 端新增持续不可用。
- P0-1 RLS 收窄可能影响现有 桌面 Web 端/移动端（APK）查询（需验证 authenticated 会话仍全量可读）。
- P0-2 next_id 原子化与 P1-1 的 RPC 入参核对需联动（schema + 四端调用方）。

---

## 六、实施记录与验收（2026-08-24，已按计划实行）

- **整体状态**：P0（1-5）全部落地；P1（1-4）全部落地；缓存专项 3/5（C-2 force 前备份、C-4 O(n) 读未做）；P2 5/6（P2-6 虚拟化/组件拆分未做，渐进项）。
- **Review 阶段额外修复**：P2-1/P0-4 升级迁移（旧明文 key 迁安全存储）、C-5 并发共享 Promise、C-3 水位仅前进保护、next_id 关联表自愈映射补全（main_mold_wire_rel/scissor_wire_rel）、**operation_log 云端表缺失**（schema 从未建，桌面 Web 端操作日志静默失败 → 补建表 + 服务端填充 user/platform 触发器）。
- **改动文件**：`supabase/schema.sql`、`supabase/rls_security.sql`、`scripts/backup_supabase.py`、`mold_mobile/pubspec.yaml`、`mold_mobile/lib/services/{sync_service,agent_config}.dart`、`src-tauri/src/{records,excel,attachments}.rs`、`src/api/web/{crud,sync,cache,backup,agent}.ts`、`src/api/index.ts`、`src/views/{Agent,DataBackup}.vue`。
- **验收**：前端 lint 0 错误；Rust/Flutter/SQL 需构建与部署验证。详细逐项结论见 `.codebuddy/memory/2026-08-24.md`「v0.2.2 Review + 验收」。
- **待部署/验证（用户操作）**：① Supabase SQL Editor 执行 `rls_security.sql` + `schema.sql`（**先执行 `select email from auth.users;` 核对邮箱域名是否在白名单**，否则新 RLS 会拒登录会话）；② `build_desktop.ps1`（Rust）；③ `flutter pub get` + `build_apk.ps1` / `build_pwa.ps1`；④ `npm run build:web` + `scripts/deploy-web.ps1`；⑤ 桌面 Web 端实际新增一条记录，核对 id 前缀（LS/CT）与跨端不撞号。
