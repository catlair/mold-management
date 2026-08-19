---
name: PWA 迁移实施（B1 IndexedDB 只读缓存 + PWA 安全加固）
overview: 将 Flutter 移动端迁移为 PWA：生成 web 平台与 PWA 配置、数据层条件导出（Android 保持 sqflite、Web 用 IndexedDB 只读缓存）、隔离 dart:io、同步链路 Web 化、离线写禁用、响应式适配，并对 PWA 单独做安全加固（anon key + RLS + Supabase Auth 登录，APK 保持 secret key 现状不变），产出可部署 PWA 构建。
design:
  styleKeywords:
    - Material Design 3
    - 手机优先
    - 响应式宽屏扩展
    - 深浅色跟随系统
    - 简洁卡片
  fontSystem:
    fontFamily: PingFang SC
    heading:
      size: 20px
      weight: 600
    subheading:
      size: 16px
      weight: 500
    body:
      size: 14px
      weight: 400
  colorSystem:
    primary:
      - "#1565C0"
      - "#1976D2"
    background:
      - "#F5F6F8"
      - "#121212"
    text:
      - "#212121"
      - "#FFFFFF"
      - "#757575"
    functional:
      - "#2E7D32"
      - "#C62828"
      - "#F9A825"
todos:
  - id: web-platform-init
    content: 生成 web/ 平台与 PWA 配置（manifest、图标、index.html meta、Service Worker 资产缓存）
    status: completed
  - id: data-layer-abstraction
    content: 抽象 DbService 条件导出，实现 sembast_web IndexedDB 数据层（db_service_io/web）
    status: completed
    dependencies:
      - web-platform-init
  - id: dart-io-isolation
    content: 隔离 dart:io：日志改共享存储、同步去文件依赖、AI 图片改 XFile/Image.memory
    status: completed
    dependencies:
      - data-layer-abstraction
  - id: pwa-security
    content: 用 [skill:supabase] 建 RLS SQL 并配置 CORS，新增登录页与 kIsWeb anon key 分流
    status: completed
    dependencies:
      - web-platform-init
      - data-layer-abstraction
  - id: sync-web-path
    content: 同步链路 Web 化落 IndexedDB，connectivity_plus 在线监听与离线写入口禁用
    status: completed
    dependencies:
      - dart-io-isolation
      - pwa-security
  - id: responsive-layout
    content: 宽屏响应式适配：HomeShell NavigationRail 分支与列表网格布局
    status: completed
    dependencies:
      - sync-web-path
  - id: build-verify
    content: 编写 build_pwa.ps1，本地服务器验证 PWA，回归 Android 构建与功能核对
    status: completed
    dependencies:
      - pwa-security
      - sync-web-path
      - responsive-layout
---

## 产品概述

将 Flutter 移动端（mold_mobile/）迁移为 PWA，采用已确认的 **B1 方案：IndexedDB 只读缓存，离线只读、在线可写**。功能与现有 Flutter 移动端完全对齐（首页/螺丝/牙板/冲头/助手/更多 6 Tab），不采用 PC 端 Vue 代码，不新增自建后端（Supabase REST 为数据通道）。

**安全加固范围（2026-08-17 用户确认）**：仅对 PWA 做安全加固（anon key + RLS + 登录页）；APK 保持 secret key 直连现状不动，PC 桌面端（service_key）不受影响，直至未来新版本再统一切换。

**分支策略（2026-08-17 用户确认）**：新建 feature 分支 `feat/pwa` 开发，全部改造在分支内完成并本地验证（flutter build web + apk 回归），验收通过后合并回 `main` 并推送；`main` 在开发期间保持可用状态。

## 核心功能

- 生成 web/ 平台与 PWA 配置（manifest、图标、index.html meta、Service Worker 资产缓存）
- 数据层条件导出抽象：Android/iOS 走 sqflite 本地 SQLite（原样），Web 走 IndexedDB 只读缓存（sembast_web），对外 `DbService` 单例接口不变、业务调用方零改动
- 隔离 6 处 dart:io 引用（数据库文件路径、日志写文件、AI 图片读取/展示），Web 端全部兼容化
- 同步链路 Web 化：Supabase 全量/增量同步结果落 IndexedDB，水位与凭据存 localStorage
- 离线写入禁用：connectivity_plus 监听在线状态，离线时新增/编辑/删除/出入库入口禁用并提示
- 安全加固（仅 PWA）：32 张业务表 + agent_knowledge + id_sequences 开启 RLS；新增登录页（Supabase Auth 固定账号：多个预设账号，账号+密码，内部映射固定邮箱，禁止注册，token 存 localStorage 刷新不掉线）；kIsWeb 分流——Web 用 anon key + 登录，非 Web 用 secret key 现状
- 宽屏响应式适配：PC/平板浏览器下 NavigationRail + 内容区/网格布局，保留手机优先体验
- build_pwa.ps1 构建脚本（与 build_apk.ps1 同构，注入 anon key）+ Supabase CORS 白名单 + 本地服务器验证 + Android 构建回归

## 技术选型

- 保留现有栈：Flutter（Dart SDK >= 3.4.0）+ supabase_flutter ^2.17.1 + http + flutter_markdown + image_picker + shared_preferences
- 新增 Web 数据层：`sembast_web`（纯 Dart IndexedDB 封装，无原生通道，支持 Web 编译）
- 在线检测：`connectivity_plus`（Web 支持，监听 navigator.onLine）
- 认证：supabase_flutter 内置 Auth（Web 端 token 持久化 localStorage）；固定账号经 Auth 后台预置（Admin API 建用户，UI 显示账号+密码，内部映射到固定邮箱）
- 构建：沿用 build_apk.ps1 的 .dev 注入模式，新增 build_pwa.ps1

## 实施思路

### 关键技术决策

1. **数据层条件导出（核心，双端零回归）**：`db_service.dart` 改为条件导出入口（`export 'db_service_io.dart' if (dart.library.js_interop) 'db_service_web.dart'`），对外保留 `DbService` 单例与全部现有方法签名（open/close/rowsOf/insertRow/deleteRow/rawDelete/importSupabaseData/upsertRows/generateSeqId 等）。

- `db_service_io.dart`：现有 sqflite 实现 + 备份目录逻辑原样迁移（APK 行为不变）。
- `db_service_web.dart`：sembast_web 实现——`rowsOf` 读全表、`importSupabaseData` 整表替换（单事务批量写）、`upsertRows` 按 id 覆盖、`rawDelete` 支持按表+字段条件删（关联表清理场景）；`backupLocalDb` 返回 null（调用方已容错）；`generateSeqId` 复用现有纯 Dart 逻辑。

2. **日志隔离**：`error_log.dart`/`app_log.dart` 改共享存储抽象——io 走文件、web 走 shared_preferences（localStorage 日志列表，上限 200 条），设置页日志查看/复制逻辑不变。
3. **AI 图片多模态**：`agent_service.dart:388` 改 `XFile.readAsBytes()`（image_picker Web 返回 XFile）；`agent_page.dart:980,1250` 改 `Image.memory`，io/web 差异由 XFile 统一。
4. **同步链路 Web 化**：`sync_service.dart` 移除 `getApplicationDocumentsDirectory`/`File` 依赖（备份仅 io 端），落库走 `DbService` 抽象，Web 自动落 IndexedDB；水位与凭据存 shared_preferences。
5. **安全加固（仅 PWA）**：

- 数据库：新增 `supabase/rls_security.sql`——32 张业务表 + agent_knowledge + id_sequences 全部 `ENABLE ROW LEVEL SECURITY` + policy `for all to authenticated using (true) with check (true)`（**不用已废弃的 `auth.role()` 写法**）。安全模型=内部员工共享数据集，所有已认证固定账号可访问全部行（非多租户隔离）；不开启匿名登录（避免匿名用户带 authenticated 角色穿透 policy）。**关键事实（已验证）**：service_role/secret key 与 PC 端 service_key 均绕过 RLS，APK 与桌面端行为完全不变；`next_id` RPC 为 `security definer`（schema.sql:31），PWA 登录用户可正常发号。
- 代码：`kIsWeb` 分流——Web 初始化用 `SUPABASE_ANON_KEY` + 登录页（账号+密码，内部将账号映射为固定邮箱调用 signInWithPassword，返回官方 JWT token 存 localStorage 刷新不掉线）；非 Web 走 secret key 现状。
- 登录页：新增 `login_page.dart`（PWA 首次进入强制登录，未登录不进入业务页；APK 不显示该页）。账号列表在实施时由用户提供（用户名/角色），用 Supabase Admin API（SUPABASE_ACCESS_TOKEN）预置到 Auth（内部邮箱 `username@mold.local` + 密码），禁止注册。

6. **离线写禁用**：`ConnectivityService` 监听在线状态；各写入口（FAB/表单保存/出入库按钮）离线时禁用 + SnackBar "当前离线，仅可浏览"。
7. **PWA 配置**：`flutter create --platforms=web .` 生成 web/；manifest.json（name/短名/192/512 图标/theme_color）、index.html 加 apple-touch-icon 与 apple-mobile-web-app-capable；Service Worker 保持 Flutter 默认 flutter_service_worker.js（资产缓存），数据离线由 IndexedDB 承担。
8. **CORS**：用 supabase skill 配置 Supabase 项目域名白名单（本地 localhost + 正式发布域名）；AI 接口（OpenAI 兼容，agent_service.dart:311 流式）PoC 验证浏览器直连，失败则记录为需轻量代理的后续项。
9. **响应式**：`main.dart` HomeShell 宽屏分支（>840px 用 NavigationRail + 内容区，手机保持底部导航）；列表页加宽屏网格/两栏。

### 性能与可靠性

- IndexedDB 全量同步（32 表）用单事务批量写入，避免逐行事务开销；同步进度回调保持现有阶段提示。
- 业务数据量（模具厂每表数千行级）下 IndexedDB 全表读取可接受；如首页概览聚合变慢，后续可加计数缓存（本期不做）。
- 双轨并行：条件导出保证 io 端（APK）行为不变，Android 回归验证纳入验收。
- 安全加固最小侵入：RLS 开启不影响 secret key 客户端（APK/PC），仅 PWA 走 anon key + auth 路径。

### 架构设计

```mermaid
flowchart LR
    UI[UI 层: 6 Tab 页面/表单] --> SVC[服务层: entry/sync/agent]
    SVC --> DB[DbService 统一接口]
    DB -->|dart.library.js_interop 条件| WEB[Web 实现: sembast_web + IndexedDB]
    DB -->|非 Web| IO[io 实现: sqflite + SQLite 文件]
    SVC --> SUP[Supabase REST 云端真源]
    SUP --> AUTH{认证分流 kIsWeb}
    AUTH -->|Web| PWA[anon key + 登录页 + JWT]
    AUTH -->|APK| APK2[secret key 现状]
    SVC --> NET[在线状态: connectivity_plus]
    NET -->|离线| UI2[写入口禁用+提示]
    SUP -->|CORS 白名单| BROWSER[浏览器 PWA]
    WEB --> IDB[(IndexedDB 只读缓存)]
```

### 目录结构

```
mold_mobile/
├── web/                                  # [NEW] flutter create --platforms=web 生成
│   ├── manifest.json                     # [NEW] PWA 清单（名称/图标 192,512/主题色）
│   ├── icons/                            # [NEW] PWA 图标（192/512/maskable + apple-touch-icon）
│   ├── index.html                        # [MODIFY] 添加 PWA meta、苹果 meta、图标链接
│   └── flutter_bootstrap.js              # [NEW] flutter 生成
├── lib/
│   ├── data/
│   │   ├── db_service.dart               # [MODIFY] 改为条件导出入口（保留 DbService 单例签名）
│   │   ├── db_service_io.dart            # [NEW] 原 sqflite 实现迁移（含备份目录）
│   │   └── db_service_web.dart           # [NEW] sembast_web IndexedDB 实现
│   ├── services/
│   │   ├── sync_service.dart             # [MODIFY] 移除 dart:io；备份仅 io 端；落库走抽象
│   │   ├── error_log.dart                # [MODIFY] 日志存储抽象（io 文件/web localStorage）
│   │   ├── app_log.dart                  # [MODIFY] 同上
│   │   ├── agent_service.dart            # [MODIFY] 图片读改 XFile.readAsBytes
│   │   ├── connectivity_service.dart     # [NEW] 在线状态监听（connectivity_plus）
│   │   └── auth_service.dart             # [NEW] kIsWeb 分流：Web anon key+登录 / 非 Web secret key
│   ├── ui/
│   │   ├── main.dart                     # [MODIFY] HomeShell 宽屏 NavigationRail 分支 + 登录门禁
│   │   ├── login_page.dart               # [NEW] PWA 登录页（固定账号+密码，token localStorage 持久化）
│   │   ├── agent_page.dart               # [MODIFY] Image.file → Image.memory
│   │   └── (各列表页)                     # [MODIFY] 宽屏网格/两栏；离线写禁用
│   └── utils/                            # [MODIFY] 必要时补充 Web 兼容工具
├── pubspec.yaml                          # [MODIFY] 新增 sembast_web、connectivity_plus
├── build_pwa.ps1                         # [NEW] 从 .dev 注入 anon key 等 dart-define 构建 Web
├── supabase/rls_security.sql             # [NEW] RLS 开启 + authenticated policy（32 表+知识库+序列）
└── docs/pwa-feasibility.md               # [MODIFY] 追加实施记录/验收结论
```

## 实施注意事项

- **分支工作流**：所有改动在 `feat/pwa` 分支提交（工作区现有未跟踪文件 `docs/pwa-feasibility.md`、`supabase/_q_punch2.sql`、`.codebuddy/` 不入分支，`_q_punch2.sql` 为临时脚本不提交）；完成后合并回 `main`。
- **不破坏 APK 构建**：条件导出保证 io 端路径不变；完成后跑 `flutter build apk` 回归验证。
- **备份逻辑**：`backupLocalDb` 仅 io 端保留（Web 返回 null，调用方已容错）。
- **安全边界**：RLS 开启不影响 secret key 客户端（标准 Supabase 模式）；`next_id` 为 security definer，PWA 登录用户可发号；APK 构建脚本（build_apk.ps1）不改。固定账号通过 Supabase Admin API 预置（SUPABASE_ACCESS_TOKEN 调 admin.users.createUser），账号/密码不落 git 与源码。
- **CORS 为前置验证项**：第一优先用 supabase skill 配置域名白名单并 PoC 验证；AI 接口 CORS 失败则记录代理方案为后续项，不影响其余改造。
- **性能**：IndexedDB 全量同步单事务批量写；避免同步期间 UI 卡顿（异步 + 阶段回调）。
- **密钥策略**：build_pwa.ps1 注入 anon key（publishable），APK 注入 secret key 不变；.dev 配置不落 git。

## 设计说明

PWA 视觉延续移动端现有主题体系（theme.dart 深浅色/跟随系统，Material Design 3），保持品牌一致；布局为手机优先并做宽屏扩展。

### 登录页（新增，仅 PWA 显示）

- 居中卡片式布局：应用名"模具管理" + 图标 + 账号/密码输入 + 登录按钮（账号为预设固定账号，如工号/姓名拼音，后端映射内部邮箱），简洁聚焦；加载态、错误提示（错误密码/账号不存在）就地反馈
- 手机宽度下全屏居中，宽屏下悬浮卡片 + 柔和渐变背景（复用现有 kBg/kSurface 色系，不做大改）

### 宽屏适配（PC/平板浏览器）

- HomeShell 在宽度 >840px 时切换 NavigationRail（横向图标+文字，选中高亮）替代底部导航，内容区自适应
- 列表页（螺丝/牙板/冲头/库存）宽屏下改两栏/网格卡片布局，充分利用横向空间；搜索框固定在页首

### 离线状态

- 顶部/写入口处展示离线提示条（在线/离线徽标），离线时写按钮置灰并提示"当前离线，仅可浏览"，避免误操作

### 交互一致性

- 沿用现有组件（searchable_picker、spec_input_field 等）与颜色 getter（kBg/kSurface/kText），响应式分支仅改布局容器，不改组件行为

## Agent Extensions

### Skill

- **supabase**
- 用途：配置 Supabase 项目 CORS 域名白名单（本地 localhost + 正式发布域名）；执行/核验 RLS 安全加固 SQL（supabase/rls_security.sql：32 表 + agent_knowledge + id_sequences 开启 RLS 与 `TO authenticated` policy）；用 Admin API 预置多个固定账号（用户提供账号/角色清单）；核验 next_id RPC 的 security definer 与 anon key 可调用性，确保 PWA 固定账号登录后读写链路畅通。
- 预期结果：PWA 域名可直连 Supabase REST；RLS 生效且不影响 APK/PC 端 secret key 访问；登录用户可正常查表、发号、写入。

### SubAgent

- **code-explorer**
- 用途：实施中批量核对所有 `DbService` 方法调用点、`File`/`Image.file` 引用点与各写入口（FAB/表单保存/出入库按钮），确保条件导出抽象与离线禁用覆盖完整、无遗漏引用。
- 预期结果：改造点清单（文件+行号）与调用方回归核对结论，作为抽象改造完成度验收依据。