# 会话摘要：AI 助手修复与优化（v0.1.8）

> 用途：压缩/新开会话时粘贴到 CodeBuddy 对话开头，无缝继续本任务。
> 生成日期：2026-08-16

## 项目背景

模具管理桌面端与移动端应用：
- **桌面端（Tauri）**：Tauri + Vue（`src/`、`src-tauri/`）
- **移动端**：Flutter（`mold_mobile/`）
- **云端真源**：Supabase（`supabase/`）
- 版本统一为 0.1.8；已部署 schema v2（`set_updated_at()` 触发器 + 增量同步 `updated_at > 水位`）

## 最近核心任务：AI 助手"虚假创建"根因与修复（已完成）

**问题**：用户让 AI 新增螺丝含冲头，AI 声称"已新增 CT0037"但数据里查不到。

**根因**（用户实测铁证：错误日志为空 + 警告"changes 为空"）：
AI 模型未输出结构化 `{"changes":[...]}` JSON，执行器根本没被调用，AI 纯自然语言嘴炮。

**已实施的修复**（移动端 `agent_service.dart`）：
1. **用户消息末尾强提醒输出格式**（核心修复）：
   ```dart
   const formatReminder = '\n\n【输出格式强制要求】如果需要新增/修改/删除任何'
       '业务数据或知识库条目，你必须在回复末尾输出以下 JSON 结构（不要省略）：'
       '```json\n{"changes":[{"operation":"add|update|delete|add_knowledge|remove_knowledge",'
       '"table":"表名","id":"记录id(新增可空)","fields":{"字段key":"新值"}}]}\n```'
       '若不需要任何数据变更，省略 changes 即可。绝不能在回答中声称「已新增/已创建/'
       '已修改/已删除」，除非你确实输出了对应的 changes。';
   ```
   拼接到 `_buildUserContent(question, images) + formatReminder`。
2. `max_tokens`：4096 → 8192。
3. 用户已实测确认"成功"。

## 其他已完成的 AI 相关改动

- **桌面端与移动端螺丝级联**：
  - `mold_mobile/lib/services/agent_change_executor.dart` 的 `_addScrewSpec`
  - `src-tauri/src/lib.rs` 的 `agent_add_screw_spec` / `agent_update_screw_spec`
  - 按名称查找或创建冲头/牙板并建关联表
- **`_dedupeChanges`**：过滤螺丝 add 已级联的同名冲头/牙板 add。
- **`execute` catch 中记 `AppLog.log`**；`AgentChatResult` 增加 `pendingChanges`；移动端 UI 增加待确认变更卡片（`_pendingChangesCard`）。
- **桌面端与移动端"用户强调了两次"修复**：history 排除本次用户消息（移动端 `_messages.length - 2`；桌面 Web 端 `buildHistory()` 末尾 user 消息 `pop()`）。

## 冲头搜索修复（已完成）

- 冲头列表页 `punch_page.dart` 列表搜索改用 `punchNameContains`（与选择器 `screw_spec_form_page.dart` 一致）。
- `20p` 可命中 `JMP M20-5`；`punchNameContains('JMP M20-5','20p')` = true。
- 此前列表页用 `rowMatches` + `matchPunchNames`（整串等价），导致 `-5` 后缀不命中。

## 已验证无需改动的点

- `punchNameContains('JMP M20-5', '20p')` 已命中（short=`20p-5` contains `20p`），Dart 测试全 PASS。

## 关键文件

- `mold_mobile/lib/services/agent_service.dart`（formatReminder、max_tokens=8192）
- `mold_mobile/lib/services/agent_change_executor.dart`（级联/去重/AppLog）
- `mold_mobile/lib/ui/agent_page.dart`（history 修复、待确认卡片）
- `mold_mobile/lib/ui/punch_page.dart`（冲头搜索 20p 修复）
- `src-tauri/src/lib.rs`（PC 级联、apply_agent_changes）
- `mold_mobile/lib/ui/theme.dart`、`main.dart`、`more_page.dart`（主题切换，KeyedSubtree 强制重建）

## 当前 git 状态（未提交）

- 已修改：`mold_mobile/lib/services/agent_service.dart`、`src-tauri/src/agent.rs`、`src-tauri/src/db.rs`、`src-tauri/src/excel.rs`、`src-tauri/src/lib.rs`、`mold_mobile/lib/ui/punch_page.dart`
- 未跟踪：`supabase/_q_punch2.sql`

## 待办 / 遗留

- `tool/_verify_punch_contains.dart` 临时脚本仍在工作区（删除曾被环境拦截），可清理。
- 注意：公差表已恢复常驻 `_businessRulesPrompt` / `BUSINESS_RULES_PROMPT`，勿再拆分。

## 关键用户反馈（教训）

- 用户强调：先做事实核查，禁止先加代码后猜根因；AI 输出必须在回答中体现真实执行。
- 用户强调：压缩会话指的是压缩 CodeBuddy 对话本身，不是改任何 AI 提示词或数据量代码。

## 螺丝规格关联外显改造（2026-08-18，已完成代码侧）

**业务约定**：螺丝规格关联多个牙板/冲头时，主表 `screw_spec` 只在 `punch`/`die` 字段存「外显的那一个」；完整关联列表存关联表（`punch_screw_rel`/`die_screw_rel`）；外显标记走关联表 `isPrimary` 字段。桌面端（Tauri）列表与打印只显示外显一个，可点击查看全部并设置外显（`showPunchDialog`/`showDieDialog`/`setPunchPrimary`/`setDiePrimary`）。

**根因**：Rust `agent_add_screw_spec`/`agent_update_screw_spec` 把 AI 给的多个冲头/牙板名用 `"、"` join 后写入主表 `punch`/`die`，违反约定。受影响脏数据 LS0019/LS0022（主表 die 存了多值字符串）。

**改动**：
1. `src-tauri/src/lib.rs`：两个 agent 函数主表只写 `punch_names[0]`/`die_names[0]`（第一个）；关联表写入时第一个关联标 `isPrimary=true`，其余 false。
2. `src-tauri/src/lib.rs`：补全缺失的 `dedupe_agent_changes`（过滤同批螺丝级联已创建的同名冲头/牙板 add）——此前该函数被调用但未定义，阻塞 桌面端（Tauri） cargo 编译。
3. `supabase/schema.sql`：`punch_screw_rel`/`die_screw_rel` 增加 `"isPrimary" boolean not null default false`。
4. `src-tauri/src/excel.rs`：SHEETS 两个关联表加 `("外显", "isPrimary")` 列。
5. `src/views/ScrewSpec.vue`：`setPunchPrimary`/`setDiePrimary` 改为同时更新关联表 `isPrimary`（选中 true，其余 false）+ 同步主表 `punch`/`die`。
6. 前端读取兜底（多值取第一个）已按用户要求撤销——桌面端（Tauri）只认 isPrimary，历史多值不兜底。

**用户决策**：
- 方案 A（关联表加 isPrimary 字段）+ 最小修复（AI 写入只取第一个）。
- 数据库只加列、不动历史数据，避免影响老版本安卓（旧移动端只读缓存不受影响）。
- 老版本安卓无需回退；直到新移动端发布。

**待用户操作**：在 Supabase Dashboard → SQL Editor 手动执行：
```sql
ALTER TABLE public.punch_screw_rel ADD COLUMN IF NOT EXISTS "isPrimary" boolean not null default false;
ALTER TABLE public.die_screw_rel ADD COLUMN IF NOT EXISTS "isPrimary" boolean not null default false;
```
（Management API 查询端点 403，无法自动执行）

## CF 代理 + 附件上传（2026-08-18，已完成并部署）

**AI Agent CF 代理（解决 PWA 跨域 CORS）**：
- `mold_mobile/cf/llm_proxy/worker.js`：纯 CORS 中继 Worker，**不持有任何 API Key**（用户自填 key 透传），支持多服务商（opencode/deepseek/openai/glm/qwen），已部署 `https://mold-llm-proxy.hi-dd7.workers.dev`。
- PWA 端：`agent_config.dart` 加 `provider` 字段 + `AgentPreset.provider` + `viaCfProxy`/`cfProvider` getter；`kAgentPresets` 加「DeepSeek（CF 代理）」「OpenCode Zen（CF 代理）」预设（endpoint 指向 CF 代理，provider 标记上游）；`agent_service.dart` 走代理时带 `X-Provider` 头 + body `provider` 字段，key 始终透传（用户本地填）。
- `agent_settings_page.dart` 保存配置时带上 provider。

**附件上传（移动端（APK）/移动 Web 端（PWA），存 Supabase）**：
- `mold_mobile/lib/services/attachment_service.dart`：上传二进制到 Storage bucket `mold-attachments`（路径 `{screwSpecId}/{attachmentId}`）+ upsert 元数据到 `attachments_meta` 表（字段 id/screwSpecId/displayName/fileName/mimeType/size/relativePath/annotations/sortOrder/createdAt）。API 用 supabase_flutter 2.17.1 的 `storage.from(bucket).upload/download/getPublicUrl`。
- `detail_sheet.dart` 螺丝详情页：AppBar 加「上传附件」按钮（image_picker 选图），body 加附件卡片（缩略图列表，点看大图，长按删除）。
- **Supabase 云端已执行**（Management API）：创建 bucket `mold-attachments`（public）；`attachments_meta` 表 RLS policy `att_meta_all_auth`（authenticated 全权）；`storage.objects` policy `att_bucket_upload/delete/select`（限 mold-attachments bucket）。
- 端到端验证通过：authenticated 上传二进制（200）、写元数据（201）、读清单（成功）。
- 已部署 CF（`cy.thefish.icu`，版本 a9a0be4a）。

## PDF 附件优化：预渲染缩略图 + 删除同步清理（2026-08-19）

**背景**：上一轮已实现 PDF 上传/预览（pdfx + Supabase）。本轮在「PDF 预览图」基础上继续优化：删除/修改同步处理缩略图；PDF 不点击不加载只显示预览图；预览图压缩省流量。

**改动**：
- `attachment_service.dart`：`upload()` 检测 PDF 后调 `_renderAndUploadThumb()`（320px JPEG 首页缩略图，路径 `{id}.thumb.jpg`）写 `thumb_path`；`delete()` 同步删原文件 + `.thumb.jpg`；新增 `thumbUrl()` / `downloadBytes()`；`ScrewAttachmentMeta` 加 `thumbPath`（读 `thumb_path`）。
- `detail_sheet.dart`：移除实时解析的 `_PdfThumbWidget`；列表 PDF 走 `_pdfThumbDisplay()`（有 thumbUrl 用 `Image.network` 回退 `_pdfThumb()`，无则直接占位，不实时加载）；`_viewPdf`/`_PdfPreviewDialog` 用 `PdfControllerPinch`+`PdfViewPinch`；图片加 `loadingBuilder`+`frameBuilder` 渐显防白屏。
- `cf/attachments/worker.js`：DELETE 改为 `Promise.allSettled([bucket.delete(key), bucket.delete(key+'.thumb.jpg'), bucket.delete(key+'.thumb.png')])`。
- `supabase/schema.sql` + `migrate_attachment_thumb.sql`：`attachments_meta` 加 `thumb_path text`（已云端执行）。
- `build_apk.ps1` / `build_pwa.ps1`：注入 `APP_VERSION` 追加 git 短哈希。

**完整执行记录**：见 `docs/features/pdf-attachments-2026-08-19.md`（含详细时间 + git hash + 构建/部署步骤）。

**提交与部署**：2026-08-19 提交并推送到 `origin/feat/pwa`，随后 `wrangler deploy` 主站 `cy.thefish.icu` + attachments worker。

**经验**：Management API 的 `/database/query` 端点用 **curl 可通**（HTTP 201），但 Python urllib 被 CF 指纹拦截（403 1010）；多行 SQL 需转成单行或用 Python 写 JSON 到临时文件再 `curl --data-binary @file`。
