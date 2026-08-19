---
name: 移动端迁移 PWA 可行性分析
overview: 分析模具管理移动端（Flutter）迁移到 PWA 的可行性，识别 Web 兼容性障碍（dart:io、sqflite、path_provider）、评估迁移路线与改造工作量，输出可行性分析文档。
todos:
  - id: inventory-mobile
    content: 使用 [subagent:code-explorer] 盘点移动端全部功能模块、数据流与 dart:io 改造点清单
    status: completed
  - id: route-a-flutter-web
    content: 评估 Flutter Web PWA 路线：sqflite/path_provider 替代方案、dart:io 条件导入、Service Worker 离线与 IndexedDB
    status: completed
    dependencies:
      - inventory-mobile
  - id: route-b-vue-pwa
    content: 评估复用 PC 端 Vue 改造 PWA 路线：功能对齐度、Tauri invoke 依赖替代、移动端独有功能还原成本
    status: completed
    dependencies:
      - inventory-mobile
  - id: compare-write-doc
    content: 双路线对比矩阵与结论，撰写 docs/pwa-feasibility.md 可行性分析文档
    status: completed
    dependencies:
      - route-a-flutter-web
      - route-b-vue-pwa
---

## 产品概述

对当前 Flutter 移动端（mold_mobile/）迁移为 PWA（Progressive Web App）的可行性进行系统性分析，产出决策参考文档（docs/pwa-feasibility.md）。分析基于代码库事实，覆盖技术路线评估、兼容性障碍与改造方案、离线能力、工作量估算、风险与建议，供是否迁移/如何迁移的决策依据。

## 核心功能

- 盘点移动端全部功能模块与数据流（Supabase 云端真源 → 本地 SQLite → UI）
- 评估两条路线：A=Flutter Web 编译 PWA（保留 Dart 代码复用）；B=复用 PC 端 Vue 改造 PWA
- 逐项核对第三方依赖与 dart:io 引用点的 Web 兼容性，给出改造方案
- 双路线对比矩阵（工作量/还原度/离线/部署/维护/技能匹配）与推荐结论
- 产出可验证的分析文档（引用具体文件路径与行号，不做臆测）

## 技术选型

分析对象为现有 Flutter 移动端（mold_mobile/，Flutter SDK>=3.4.0）与 PC 端 Vue（src/），不新增代码，仅产出分析文档。

## 实施思路

### 关键技术决策

- 路线 A（Flutter Web PWA）：基于已探明的障碍——sqflite 不支持 Web（需 IndexedDB 替代：drift/sembast）、path_provider 不可用（条件导入降级）、6 个文件直接引用 dart:io（db_service/sync_service/error_log/app_log/agent_service/agent_page）——逐点给出改造方案；评估 Flutter Web 默认 Service Worker 资产缓存 + IndexedDB 离线库能力。
- 路线 B（复用 Vue PWA）：盘点 PC 端 Vue 功能与移动端对齐度、Tauri invoke 原生依赖（文件系统/WebDAV/备份）在 PWA 下的替代点，估算移动端独有功能（离线 SQLite、AI 多模态）还原成本。
- 结论采用对比矩阵 + 明确推荐；如存在混合方案（如 Flutter Web 仅保留轻量查询版）一并评估。

### 分析依据

- 代码事实：mold_mobile/pubspec.yaml 依赖清单；sync_service.dart/db_service.dart/error_log.dart/app_log.dart/agent_service.dart/agent_page.dart 的 dart:io 引用点（已确认无 MethodChannel）。
- 官方支持矩阵：sqflite 不支持 Web、path_provider 需降级、shared_preferences/supabase_flutter/http/flutter_markdown/image_picker 原生支持。
- 工作量估算按模块人日给出区间，标注假设前提。

## Agent Extensions

### SubAgent

- **code-explorer**
- 用途：大范围遍历 mold_mobile/lib 与 src/，盘点功能模块清单、依赖使用点、dart:io 各引用上下文（读文件/写日志/数据库路径/备份目录/图片读取），确保分析文档基于完整代码事实。
- 预期结果：输出功能矩阵、依赖 Web 支持表、dart:io 改造点清单（文件+行号），作为分析文档的事实底座。