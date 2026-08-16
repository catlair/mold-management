# 会话摘要：AI 助手修复与优化（v0.1.8）

> 用途：压缩/新开会话时粘贴到 CodeBuddy 对话开头，无缝继续本任务。
> 生成日期：2026-08-16

## 项目背景

模具管理双端应用：
- **PC 端**：Tauri + Vue（`src/`、`src-tauri/`）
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

- **双端螺丝级联**：
  - `mold_mobile/lib/services/agent_change_executor.dart` 的 `_addScrewSpec`
  - `src-tauri/src/lib.rs` 的 `agent_add_screw_spec` / `agent_update_screw_spec`
  - 按名称查找或创建冲头/牙板并建关联表
- **`_dedupeChanges`**：过滤螺丝 add 已级联的同名冲头/牙板 add。
- **`execute` catch 中记 `AppLog.log`**；`AgentChatResult` 增加 `pendingChanges`；移动端 UI 增加待确认变更卡片（`_pendingChangesCard`）。
- **双端"用户强调了两次"修复**：history 排除本次用户消息（移动端 `_messages.length - 2`；PC 端 `buildHistory()` 末尾 user 消息 `pop()`）。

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
