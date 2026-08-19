---
name: PWA 迁移实施（B1 IndexedDB 只读缓存）
overview: 将 Flutter 移动端迁移为 PWA：生成 web 平台、配置 PWA 清单/Service Worker、将本地 SQLite 数据层抽象为接口并用 IndexedDB 实现只读缓存（B1 方案）、隔离 dart:io 引用、离线禁用写入、响应式适配，产出可部署的 PWA 构建。
todos:
  - id: web-platform-init
    content: 生成 web/ 平台与 PWA 配置（manifest、图标、index.html meta）
    status: pending
  - id: data-layer-abstraction
    content: 抽象 DbService 条件导出，实现 sembast_web IndexedDB 数据层
    status: pending
    dependencies:
      - web-platform-init
  - id: dart-io-isolation
    content: 隔离 dart:io：日志改 localStorage、同步去文件依赖、AI 图片改 XFile/Image.memory
    status: pending
    dependencies:
      - data-layer-abstraction
  - id: sync-web-path
    content: 同步链路 Web 化：落 IndexedDB、在线状态监听、离线写入口禁用
    status: pending
    dependencies:
      - dart-io-isolation
  - id: responsive-layout
    content: 宽屏响应式适配：NavigationRail 分支与列表网格布局
    status: pending
    dependencies:
      - sync-web-path
  - id: build-verify
    content: 编写 build_pwa.ps1，用 supabase skill 配置 CORS，本地服务器验证并回归 Android 构建
    status: pending
    dependencies:
      - responsive-layout
---

## 产品概述

将 Flutter 移动端（mold_mobile/）迁移为 PWA，采用已确认的 **B1 方案：IndexedDB 只读缓存，离线只读、在线可写**。功能与现有 Flutter 移动端完全对齐（首页/螺丝/牙板/冲头/助手/更多 6 Tab），不采用 PC 端 Vue 代码，不新增自建后端（Supabase REST 为数据通道）。产出与 APK 双轨并行的免安装 Web 入口。

## 核心功能

- 生成 web/ 平台与 PWA 配置（manifest、图标、index.html meta、Service Worker 资产缓存）
- 数据层条件导出抽象：Android/iOS 走 sqflite 本地 SQLite，Web 走 IndexedDB 只读缓存（sembast_web），对外接口不变
- 隔离 6 处 dart:io 引用（数据库文件路径、日志写文件、AI 图片读取/展示），Web 端全部兼容化
- 同步链路 Web 化：Supabase 全量/增量同步结果落 IndexedDB，水位与凭据存 localStorage
- 离线写入禁用：检测在线状态，离线时新增/编辑/删除/出入库入口禁用并提示
- 宽屏响应式适配：PC/平板浏览器下 NavigationRail + 网格布局，保留手机优先体验
- 构建脚本 build_pwa.ps1（与 build_apk.ps1 同构，从 .dev 注入 dart-define）+ Supabase CORS 域名白名单配置 + 本地服务器验证

## 技术选型

- 保留现有栈：Flutter（Dart SDK >= 3.4.0）+ supabase_flutter + http + flutter_markdown + image_picker + shared_preferences
- 新增 Web 数据层：`sembast_web`（纯 Dart IndexedDB 封装，无原生通道，支持 Web 编译）
- 在线检测：`connectivity_plus`（Web 支持，监听 navigator.onLine）
- 构建：沿用 build_apk.ps1 的 .dev 注入模式，新增 build_pwa.ps1

## 实施思路

### 关键技术决策

1. **数据层条件导出（核心）**：将 `DbService`（db_service.dart）拆为：

- `db_service.dart`：仅做条件导出（`export 'db_service_io.dart' if (dart.library.js_interop) 'db_service_web.dart'`），对外保留 `DbService` 单例与现有方法签名（open/close/rowsOf/insertRow/deleteRow/rawDelete/importSupabaseData/upsertRows/generateSeqId 等），**业务调用方零改动**。
- `db_service_io.dart`：现有 sqflite 实现 + 备份目录逻辑（原样迁移）。
- `db_service_web.dart`：sembast_web 实现——`rowsOf` 读全表、`importSupabaseData` 整表替换（批量事务）、`upsertRows` 按 id 覆盖、`rawDelete` 支持按表+字段条件删（关联表清理场景）；`backupLocalDb` 在 Web 返回 null；`generateSeqId` 复用现有纯 Dart 逻辑。

2. **日志隔离**：`error_log.dart`/`app_log.dart` 改为共享存储抽象——io 走文件、web 走 `shared_preferences`（localStorage 存日志列表，上限 200 条），设置页日志查看/复制逻辑不变。
3. **AI 图片多模态**：`agent_service.dart:388` 改 `XFile.readAsBytes()`（image_picker Web 返回 XFile）；`agent_page.dart:980,1250` 改 `Image.memory`。通过 `XFile` 统一处理 io/web 差异。
4. **同步链路**：`sync_service.dart` 移除 `getApplicationDocumentsDirectory`/`File` 依赖（备份仅 io 端执行），同步结果写入走 `DbService` 抽象，Web 自动落 IndexedDB。
5. **离线写禁用**：同步服务维护在线状态（connectivity_plus 监听），各写入口（FAB/表单保存/出入库按钮）在离线时禁用并 SnackBar 提示"当前离线，仅可浏览"。
6. **PWA 配置**：`flutter create --platforms=web .` 生成 web/；manifest.json（name/短名/192/512 图标/theme_color）、index.html 加 apple-touch-icon 与 apple-mobile-web-app-capable；Service Worker 保持 Flutter 默认 flutter_service_worker.js（资产缓存），数据离线由 IndexedDB 承担。
7. **CORS**：Supabase Dashboard 配置允许的域名白名单（本地 localhost + 正式发布域名）；AI 接口（OpenAI 兼容，agent_service.dart:311 流式）PoC 验证浏览器直连，失败则记录为需轻量代理（Cloudflare Worker）的后续项。
8. **响应式**：`main.dart` HomeShell 宽屏分支（>840px 用 NavigationRail + 内容区，手机保持底部导航）；列表页加宽屏网格/两栏。

### 性能与可靠性

- IndexedDB 全量同步（32 表）用单事务批量写入，避免逐行事务开销；同步进度回调保持现有阶段提示。
- 业务数据量（模具厂每表数千行级）下 IndexedDB 全表读取可接受；如首页概览聚合变慢，后续可加计数缓存（本期不做）。
- 双轨并行：改动不破坏 Android 构建路径（条件导出保证 io 端行为不变），Android 回归验证纳入验收。

### 架构设计

```mermaid
flowchart LR
    UI[UI 层: 6 Tab 页面/表单] --> SVC[服务层: entry/sync/agent]
    SVC --> DB[DbService 统一接口]
    DB -->|dart.library.js_interop 条件| WEB[Web 实现: sembast_web + IndexedDB]
    DB -->|非 Web| IO[io 实现: sqflite + SQLite 文件]
    SVC --> SUP[Supabase REST 云端真源]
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
│   │   ├── sync_service.dart             # [MODIFY] 移除 dart:io 依赖；备份仅 io 端；落库走抽象
│   │   ├── error_log.dart                # [MODIFY] 日志存储抽象（io 文件/web localStorage）
│   │   ├── app_log.dart                  # [MODIFY] 同上
│   │   ├── agent_service.dart            # [MODIFY] 图片读改 XFile.readAsBytes
│   │   └── connectivity_service.dart     # [NEW] 在线状态监听（connectivity_plus）
│   ├── ui/
│   │   ├── main.dart                     # [MODIFY] HomeShell 宽屏 NavigationRail 分支
│   │   ├── agent_page.dart               # [MODIFY] Image.file → Image.memory
│   │   └── (各列表页)                     # [MODIFY] 宽屏网格/两栏；离线写禁用
│   └── utils/                            # [MODIFY] 必要时补充 Web 兼容工具
├── pubspec.yaml                          # [MODIFY] 新增 sembast_web、connectivity_plus
├── build_pwa.ps1                         # [NEW] 从 .dev 注入 dart-define 构建 Web + 输出产物目录
└── docs/pwa-feasibility.md               # [MODIFY] 追加实施记录/验收结论
```

## 实施注意事项

- **不破坏 Android 构建**：条件导出保证 io 端路径不变；完成后跑一次 `flutter build apk` 回归。
- **备份逻辑**：`backupLocalDb` 仅 io 端保留（Web 无文件系统，返回 null，调用方已容错）。
- **密钥暴露可接受**：Supabase secret key 经 dart-define 注入 Web bundle 可见，属内部员工 App 既定策略，不额外加固（报告已注明）。
- **CORS 为前置验证项**：第一优先 PoC，失败则记录代理方案，不影响其余改造并行。
- **性能**：IndexedDB 全量同步单事务批量写；避免同步期间 UI 卡顿（异步 + 阶段回调）。

## Agent Extensions

### Skill

- **supabase**
- 用途：配置 Supabase 项目 CORS 域名白名单（本地 localhost 与正式发布域名），并核验 key/RLS 现状，确保 Web 端 REST 直连可用。
- 预期结果：PWA 域名可访问 Supabase API；CORS 错误消除；凭据安全建议记录。

### SubAgent

- **code-explorer**
- 用途：实施中批量核对所有 `DbService`/`File`/`Image.file` 调用点与各写入口（FAB/表单保存），确保抽象改造覆盖完整、无遗漏引用。
- 预期结果：改造点清单（文件+行号）与调用方回归核对结论。