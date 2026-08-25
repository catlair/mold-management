# 移动端迁移 PWA 可行性分析报告

- 日期：2026-08-17
- 分析对象：`mold_mobile/`（Flutter 移动端，v0.1.8）迁移为 PWA
- 结论先行：**技术可行，推荐路线 A（Flutter Web 编译 PWA），以移动端为功能基准**；核心成本集中在数据层（本地 SQLite 的 Web 替代）与 Web 特有风险（CORS / 离线降级 / 凭据暴露）。按当前离线需求强度，预估改造工作量 **12~19 人日**。

---

## 1. 分析前提与范围

- **功能基准**：与现有 Flutter 移动端对齐，**不**与桌面端（Tauri）Vue 对齐。桌面端（Tauri）为桌面布局（Tauri+Vue），移动端为手机优先布局（底部 6 Tab 导航），两者交互差异大，Vue 代码不可复用（详见 §6 路线 B 排除理由）。
- **后端**：评估结论为**无需自建后端**（详见 §7）。
- 本报告全部结论基于代码事实，标注文件与行号，不包含臆测。

## 2. 移动端现状盘点（代码事实）

### 2.1 功能模块

底部导航 6 Tab：首页 / 螺丝 / 牙板 / 冲头 / 助手 / 更多（`main.dart:89-135`）。

| 模块 | 页面 | 交互特征 | Web 兼容性 |
|---|---|---|---|
| 首页/同步 | `home_page.dart` | 概览卡片 + 云端同步按钮 | ✅ 纯 UI+网络 |
| 螺丝规格 | `screw_spec_page.dart` / `screw_spec_form_page.dart` | 搜索列表 + 表单 + 可搜索多选选择器 | ✅ |
| 牙板管理 | `die_page.dart` / `die_form_page.dart` / `die_in_form_page.dart` / `die_out_form_page.dart` | 列表 + 表单 + 入库/领用 | ✅ |
| 冲头管理 | `punch_page.dart` / `punch_form_page.dart` / `punch_in_form_page.dart` / `punch_out_form_page.dart` | 列表（简写↔全写搜索）+ 表单 + 入库/领用 | ✅ |
| 库存汇总 | `inventory_page.dart` | 6 张汇总表横滑 + 搜索，**纯只读** | ✅ |
| 通用业务 | `business_list_page.dart` / `generic_form_page.dart` / `generic_in_out_page.dart` | 配置驱动的皮带/主模具/剪刀/上冲列表与出入库 | ✅ |
| AI 助手 | `agent_page.dart` | 流式对话 + Markdown + **相册选图多模态** + 变更确认执行 | ⚠️ 图片读取需改造 |
| AI 配置/知识库 | `agent_settings_page.dart` / `agent_knowledge_page.dart` | 表单 + 列表 | ✅ |
| Supabase 设置 | `supabase_settings_page.dart` | 手动填 URL/Key | ✅ |
| 更多/日志 | `more_page.dart` | 主题、错误日志、关于 | ⚠️ 日志写文件 |
| 通用组件 | `widgets/searchable_picker.dart` / `multi_searchable_picker.dart` / `spec_input_field.dart` / `tolerance_keyboard.dart` | 可搜索选择器 / 公差输入 | ✅ |

**结论**：除 AI 图片多模态外，**无任何原生能力依赖**（已确认无 `MethodChannel`/`EventChannel`）。页面全部为 Flutter 标准组件，Web 可直接渲染。

### 2.2 数据流

- 本地 SQLite：32 张业务表（`core/constants.dart`），数据库文件 `mold-data.db`（`db_service.dart:40`）。
- 云端：Supabase 同步 30 张英文表（`supabase_client.dart:10-41`）+ `agent_knowledge` 知识库表。
- 同步策略（`sync_service.dart:63-173`）：Supabase 为真源 → 本地 SQLite 副本，增量拉取（`updated_at` 水位）+ 首次全量替换。
- **关键事实**：**写操作是"云端优先"**——先写 Supabase 成功后再写本地 SQLite（`screw_spec_entry_service.dart:49-54`、`die_entry_service.dart:68-72`、`agent_change_executor.dart:248-249`）。本地 SQLite 主要服务于**离线浏览**与同步前备份。
- 同步状态/凭据存 `shared_preferences`（`sync_service.dart:20,31`）。

### 2.3 dart:io 引用点（Web 直接不可用）

| 文件:行号 | 用途 | Web 替代方案 | 改造难度 |
|---|---|---|---|
| `db_service.dart:27,36,350-353` | SQLite 文件定位 + 备份目录 | IndexedDB（或 WASM SQLite，见 §4.2） | 中（核心） |
| `sync_service.dart:88-89` | `getApplicationDocumentsDirectory` + 库文件 | 条件导入 / 移除 | 低 |
| `error_log.dart:18,26,40` | 日志写文件 | `shared_preferences` / IndexedDB / console | 低 |
| `app_log.dart:35-38,49,71,82` | 应用错误日志写文件 | 同上 | 低 |
| `agent_service.dart:388` | `File(path).readAsBytesSync()` 读图片 → base64 | `XFile.readAsBytes()`（image_picker Web 返回 XFile） | 低 |
| `agent_page.dart:980,1250` | `Image.file(File(path))` 展示本地图 | `Image.memory(bytes)` | 低 |

## 3. 第三方依赖 Web 支持矩阵

| 依赖 | Web 支持 | 说明 |
|---|---|---|
| `sqflite ^2.3.0` | ❌ **不支持** | 核心障碍，需替换 |
| `path_provider ^2.1.0` | ❌ 部分 | `getApplicationDocumentsDirectory` 不可用；改造后基本可移除 |
| `shared_preferences ^2.2.0` | ✅ | Web 落地为 localStorage |
| `supabase_flutter ^2.17.1` | ✅ | REST + Realtime 完整支持，Web 首选数据通道 |
| `http ^1.2.0` | ✅ | 支持流式（`client.send`，`agent_service.dart:311`） |
| `flutter_markdown ^0.7.4` | ✅ | |
| `image_picker ^1.1.0` | ✅ | Web 走 file input，返回 `XFile` |
| `intl ^0.20.2` | ✅ | |

## 4. 路线 A：Flutter Web 编译 PWA（推荐）

保留全部 Dart 代码，`flutter build web` 产出静态站点，配合 manifest + Service Worker 即为 PWA。功能 100% 与移动端对齐，布局按需响应式。

### 4.1 改造点清单

**A. Web 平台初始化 + PWA 配置（1~2 人日）**
- `mold_mobile/web/` 目录**不存在**，需 `flutter create --platforms=web .` 生成。
- 配置 `web/manifest.json`（应用名/图标/主题色）、`index.html` 的 iOS meta（`apple-touch-icon`、`apple-mobile-web-app-capable`）。
- 图标资源：需提供 192/512 PWA 图标（现有 `public/` 下为桌面端（Tauri）资源，可复用或重绘）。

**B. 数据层改造（3~5 人日，核心）**
- 现状：写操作云端优先，本地 SQLite 仅离线副本。因此 Web 化策略按离线需求强度分三档：
  - **方案 B1（推荐，在线为主）**：Web 下移除 SQLite，同步改为拉取快照写入 **IndexedDB**（用 `idb_shim`/`sembast` 简单 KV 缓存）。写操作不变（直接 Supabase REST）。离线仅可浏览缓存快照，**不可写**。需要将 `db_service` 访问层抽象为接口（`LocalStore`），iOS/Android 实现走 sqflite，Web 实现走 IndexedDB——**条件导入 + 接口抽象**是主要工作量。
  - **方案 B2（离线完整能力）**：`sqflite_common_ffi_web` + SQLite WASM，可完整复用现有 32 表查询逻辑，但需打包 WASM（体积 + 加载延迟），成熟度一般，且与 `path_provider` 需一并处理。
  - **方案 B3（最简单）**：纯在线，每次查询直走 Supabase REST，离线完全不可用。
- 推荐 B1：功能可对齐、成本最低；若业务现场离线查询为刚需，评估 B2。

**C. dart:io 隔离（2~3 人日）**
- 5 个服务文件（`db_service`/`sync_service`/`error_log`/`app_log`）做条件导入或 `Storage` 接口抽象。
- AI 图片：`agent_service.dart:388` 改 `XFile.readAsBytes()`；`agent_page.dart` 的 `Image.file` 改 `Image.memory`。改造很小。

**D. 响应式 UI 适配（2~3 人日）**
- 移动端为手机优先；PWA 在桌面/平板浏览器访问时需用 `LayoutBuilder`/`MediaQuery` 做宽屏分支（导航栏、列表栅格）。
- 交互补全：长按操作补充右键/按钮入口；滚轮/键盘导航。

**E. CORS 验证与联调（1~2 人日，外部依赖，风险最高）**
- Supabase REST：需在 Dashboard 配置允许的域名（标准 CORS 设置）。
- **AI 接口（OpenAI 兼容）**：浏览器跨域请求需服务端开 CORS。若第三方模型网关未开，需自建轻量代理（Cloudflare Worker / nginx）。**这是 Web 化能否落地的关键前置验证项**。

### 4.2 离线能力对比

| 能力 | 当前 APK（SQLite） | PWA（方案 B1） | PWA（方案 B2） |
|---|---|---|---|
| 在线读写 | ✅ | ✅ | ✅ |
| 离线浏览 | ✅ 全量 SQL 查询 | ✅ 缓存快照只读 | ✅ 全量 |
| 离线写入 | ✅ | ❌ | ✅ |
| 同步 | 手动/自动 | 手动/自动（IndexedDB 快照） | 与现状一致 |

PWA 的 Service Worker 默认仅缓存应用静态资源（flutter_service_worker.js）；**数据离线依赖 IndexedDB 业务缓存**，与 APK 的"完整离线库"存在差距，需业务确认离线写是否为刚需。

### 4.3 Web 特有风险

1. **CORS**（见 4.1-E）：AI 接口、Supabase 域名授权。失败则无法上线。
2. **凭据暴露**：Supabase `SUPABASE_SECRET_KEY` 经 `--dart-define` 编译期注入（`build_apk.ps1:21-23`），Web 下打进 JS bundle，DevTools 可见。APK 内同样内置但提取门槛更高。建议后续切 anon key + RLS 行级安全，或保持"内部员工 App + 内网/受限发布"策略。
3. **首屏体积**：Flutter Web（Canvaskit 渲染器）首包约 2~4MB，低端机/弱网首屏慢；可后续用 `--web-renderer html` 降级或做骨架屏。
4. **离线降级**（见 4.2）。
5. **长列表性能**：库存/业务列表在 Web 桌面宽度下数据量大时需虚拟化（现有 `ListView` 适配）。

### 4.4 工作量汇总

| 项 | 人日 |
|---|---|
| Web 平台初始化 + PWA 配置 | 1~2 |
| 数据层改造（IndexedDB 抽象 / sqflite 替代） | 3~5 |
| dart:io 隔离（日志/同步/图片） | 2~3 |
| 响应式 UI 适配 | 2~3 |
| AI 图片多模态改造 | 0.5~1 |
| CORS 验证与联调 | 1~2 |
| 浏览器矩阵测试 / 离线 / 同步回归 | 2~3 |
| **合计** | **12~19 人日** |

## 5. 路线 B：复用桌面端（Tauri）Vue 改造 PWA —— 排除

用户已明确排除，理由与代码事实一致：

1. **布局与交互差异**：桌面端（Tauri）Vue 为桌面端设计（侧边栏/表格/桌面表单），移动端 PWA 需手机优先布局（底部导航/卡片/弹层，见 §2.1），复用 Vue 意味着重写全部布局与交互，等于新建一个前端。
2. **功能对齐目标不同**：PWA 功能需与移动端对齐（离线浏览、出入库快捷流程、AI 助手、通用业务列表等），桌面端（Tauri）Vue 功能集与移动端并不相同。
3. **Tauri 依赖不可复用**：桌面端（Tauri） 62 个 `#[tauri::command]`（SQLite 直读/Excel/文件系统）依赖 Tauri 运行时，Web 下不可用，需全部另寻替代。

结论：Vue 复用路线成本 ≈ 新建 Web 前端，且无法继承 Flutter 移动端 90%+ 的代码，性价比最低。

## 6. 后端必要性评估

**结论：无需自建后端。**

- 移动端数据层已全部走 Supabase REST（`supabase_flutter` Web 完整支持），写操作云端优先、读操作由 Supabase 提供，无额外服务端逻辑。
- 桌面端（Tauri）的 command 是桌面端本地能力（本地 SQLite 直读、Excel 导入导出、文件系统），Web 环境下不适用也无需迁移——移动端本身就不依赖它们。
- **唯一潜在后端诉求**：AI 接口 CORS 代理（若第三方网关未开 CORS）。此为轻量方案（Cloudflare Worker / 边缘函数 / nginx 反代），非"后端系统"。
- 未来若需在 PWA 内做 Excel 导入导出，可用前端库（`exceljs` 等）或按需引入轻量服务，目前无此需求。

## 7. 双路线对比矩阵

| 维度 | 路线 A：Flutter Web PWA | 路线 B：复用 Vue PWA |
|---|---|---|
| 功能对齐移动端 | ✅ 100%（同一代码库） | ❌ 需重写布局/交互 |
| 代码复用率 | ~90%（数据层需改） | ~20% |
| 离线能力 | 中（IndexedDB 快照，可按需升级 WASM SQLite） | 低（无现成数据层） |
| 部署 | 静态站点（GitHub Pages / 任意 CDN） | 静态站点 |
| 维护成本 | 一套 Flutter 代码双端（APK+PWA） | 三套代码（桌面端 Vue/移动端 APK/移动 Web 端 PWA） |
| 迁移工作量 | 12~19 人日 | ≈ 新建前端（30+ 人日） |
| 风险 | CORS、凭据暴露、离线降级 | 高（重建 + 数据层从零） |
| 技能匹配 | 团队已有 Flutter 技能 | 需 Vue Web 团队 |

## 8. 建议与决策点

1. **推荐路线 A**（Flutter Web PWA），以移动端为基准，建议与 APK **双轨并行**：PWA 作为免安装轻量入口，APK 保留完整离线能力，同一 Flutter 代码库维护成本低。
2. **立项前先做 3 项 PoC 验证**（各半天）：
   - AI 接口在浏览器直连是否通过 CORS（决定是否需代理）；
   - Supabase 域名白名单配置成功；
   - IndexedDB 缓存方案在真实业务量下的读写性能。
3. **决策点**：离线写入是否为刚需？
   - 否 → 方案 B1（IndexedDB 只读缓存，成本最低）；
   - 是 → 方案 B2（WASM SQLite）或保持 APK 为主、PWA 为辅。
4. **安全加固（发布前）**：评估 Supabase 凭据由 secret key 切 anon key + RLS；限制 PWA 发布范围。
5. 若决定实施，可复用本报告的 §4.1 改造点清单直接拆解任务。

---

## 附：事实来源索引

- `mold_mobile/pubspec.yaml`：依赖清单
- `mold_mobile/lib/main.dart:89-135`：底部导航结构
- `mold_mobile/lib/data/db_service.dart:27-40,350-353,461-506`：SQLite 建表/库文件/主键迁移
- `mold_mobile/lib/services/sync_service.dart:63-173`：同步策略
- `mold_mobile/lib/services/supabase_client.dart:10-41`：同步表清单
- `mold_mobile/lib/services/agent_service.dart:311,388`：AI 流式 + 图片 base64
- `mold_mobile/lib/ui/agent_page.dart:980,1250`：Image.file 展示
- `mold_mobile/lib/services/error_log.dart`、`app_log.dart`：日志文件写入
- `mold_mobile/build_apk.ps1:21-23`：Supabase key 编译期注入
- `src-tauri/src/lib.rs`：62 个 `#[tauri::command]`（桌面端（Tauri）本地能力，与 Web 无关）
