# 会话交接文档：从 VSCode CodeBuddy 插件迁移到 CodeBuddy IDE

> 生成日期：2026-08-15
> 用途：在 CodeBuddy IDE 中打开本项目时，把这份文档作为上下文，即可无缝继续开发。

---

## 1. 项目一句话概述

**螺丝生产工厂模具出入库管理系统**，桌面端与移动端架构：
- **桌面端**：Rust (Tauri 2) + Vue 3 + Element Plus + vxe-table，数据真源在 **Supabase 云端**，本地 SQLite 副本
- **移动端**：Flutter (Dart)，通过官方 `supabase_flutter` SDK 同步同一份云端数据

数据存储演进：SQLite + 坚果云 WebDAV → **Supabase 云端真源 + 本地 SQLite 副本（双写）**

---

## 2. 当前 Git 状态（迁移时点）

- 分支：`main`，与 `origin/main` 同步
- **已推送**：`6aee39c1 feat(mobile): 冲头/牙板与螺丝双向关联跳转`（最新提交）
- **未提交的改动**：

| 文件 | 改动 |
|---|---|
| `src-tauri/src/excel.rs` | **包装箱标签导出 5行×2列 布局（当前正在迭代，尚未完成）** |
| `src-tauri/Cargo.toml` | 加了 `qrcode`、`image` 依赖（生成二维码 PNG） |
| `mold_mobile/android/gradle/wrapper/gradle-wrapper.properties` | 腾讯云镜像 `gradle-8.14.3-bin.zip` |
| `src-tauri/examples/` | 新增目录，含 `export_style_test.rs`（标签样式调试示例） |
| `src/views/BoxLabel.vue` | **包装箱标签打印/导出页面（新增文件，未跟踪）** |

> ⚠️ 待办：包装箱标签布局迭代完成后，需要 `git add` + `commit` + `push`。

---

## 3. 最近正在做的事：包装箱标签（进行中）

### 需求背景
用户提供原表格图片（A4 每页标签），要求新生成的标签**布局与原表一致**。经多轮修正，已确认：
- **每页 10 个标签，5行 × 2 列**
- 后端 `excel.rs` 的 `export_box_labels`：`chunks(10)` 分组，列偏移 `slot_idx%2==0?0:6`，行偏移 `(slot_idx/2)*7`
- 前端 `BoxLabel.vue`：`printGroups`/`buildPrintHtml` 步进 `+=10`，CSS `.page` 网格 `repeat(5,1fr)`

### 最近的布局迭代（最后一次修改）
对照用户截图的单标签放大图，调整了：
1. 标题行（名称及规格）行高 **36pt**，加粗
2. 数据行（品号/批号/最小包装数量/内包装数/包装数量）22pt
3. 公司名行 32pt，浅灰底（D9D9D9）+ 加粗 + 居中
4. A 列字段名宽 18，值合并区 BCD，二维码 110×110 覆盖标题+4行+包装数量
5. 边框全部改纯黑 `#000`（原图是黑框），字段名/公司底为 `D9D9D9`

### 关键代码位置
- `src-tauri/src/excel.rs`：
  - `export_box_labels()` — 页循环、列宽、二维码生成、5×2 摆放（约 1558 行起）
  - `write_one_label()` — 单个标签 7 行 × 5 列的内容与样式（约 1666 行起）
- `src/views/BoxLabel.vue` — 前端录入表单 + 打印预览 + 导出按钮

### ⚠️ 迁移时提醒新 IDE
- **`cargo check` 已通过**（最近一次修改后验证过）
- 二维码用 `qrcode` crate + `image` crate 生成 PNG，插入位置 `insert_image_with_offset(row_offset, c(3), &qr_image, 2, 2)`
- 若用户继续要求微调，方向可能是：二维码位置/大小、字号、行高、公司名底色
- **编译命令**：`cd src-tauri && cargo check`（Windows 下用 `Get-Content` 查看输出，注意 GBK 编码）

---

## 4. 架构与关键技术点

### 4.1 Supabase 云端（真源）
- 项目 ref：`xdujtbamwdvayishwzqi`，区域 `ap-northeast-2`，Postgres 17
- **凭据全部在 `.dev` 文件**（已 gitignore）：`SUPABASE_URL`、`SUPABASE_SECRET_KEY`、`SUPABASE_ACCESS_TOKEN`
  - ⚠️ 迁移 IDE 后确认 `.dev` 存在（位于项目根目录），内容不要提交、不要外泄
- Schema：`supabase/schema.sql`（31 张英文表 + `id_sequences` + `attachments_meta` + Storage bucket `mold-attachments`）
- 数据迁移已完成（377 行，Management API 验证过）

### 4.2 桌面端（Rust Tauri 2）
- `src-tauri/src/` 下 13 个 Rust 文件，关键：
  - `excel.rs` — 业务表 CRUD、Excel 导入导出、库存计算、**包装箱标签导出**
  - `supabase.rs` — SupabaseClient（push_row/delete_row/pull_table + Storage 附件）
  - `db.rs` — SQLite 层
  - `attachments.rs` / `backup.rs` / `webdav_sync.rs` / `agent.rs` / `secret_store.rs` / `data_package.rs` / `log.rs` / `storage.rs`
- 双写逻辑：`add_row`/`update_row`/`delete_row` 里调用 `supabase::push_change`，云端失败仅打 stderr 不影响本地
- 常用命令：`npm run tauri`（启动开发版）、`npm run build:app`（打包）、`cd src-tauri && cargo check`（只查编译）

### 4.3 前端（Vue 3）
- `src/views/` 14 个页面：ScrewSpec / Punch / Die / Belt / MainMold / Scissor / UpperPunch / Inventory / DataBackup / OperationLog / Agent / Settings / PageManagement / **BoxLabel（新）**
- `src/api/` Tauri invoke 封装；`src/components/` 17 个组件
- 关键依赖：element-plus、vxe-table、vxe-pc-ui、pdfjs-dist、qrcode、html2canvas、jspdf
- 常用命令：`npm run dev`（浏览器调试）、`npm run build`（vue-tsc + tsc + vite build）

### 4.4 移动端（Flutter）
- `mold_mobile/lib/`：
  - `services/supabase_client.dart` — `Supabase.initialize(publishableKey:)`
  - `services/supabase_config.dart` — `String.fromEnvironment('SUPABASE_URL'/'SUPABASE_KEY')` 读取构建注入变量
  - `services/sync_service.dart` — 自动同步（`ChangeNotifier` + `dataVersion++`），首页 `_autoSync()` 静默后台同步
  - `data/db_service.dart` — 本地 SQLite；`importSupabaseData` 用 `Tables.all` 固定 schema 建表 + 过滤 `updated_at`；`punchesScrews()`/`diesScrews()` 反向查询
  - `ui/` 10 个页面，`detail_sheet.dart` 的 `showToolDetail`/`_ToolDetailPage` 支持螺丝 ↔ 冲头/牙板双向跳转
- **app_links 插件修复**：pub cache 的 `app_links-7.2.1/android/build.gradle.kts` 把 `gradle:9.2.1` 改为 `8.11.0`（绕开 Google Maven 拉不到的问题）
- gradle-wrapper 用腾讯云镜像 `https://mirrors.cloud.tencent.com/gradle/gradle-8.14.3-bin.zip`
- **打包**：`build_apk.ps1` 从 `.dev` 读 key，`--dart-define` 注入 SUPABASE_URL / SUPABASE_KEY 后构建 APK

---

## 5. 移动端打包 + 发布流程（完整操作手册）

### 前置条件
- 远程仓库：`git@ssh.github.com:443/catlair/mold-management.git`（origin）
- 密钥文件：项目根目录 `.dev`（已 gitignore），含 `SUPABASE_URL` / `SUPABASE_SECRET_KEY` / `SUPABASE_ACCESS_TOKEN`
- 已发布记录：`v0.1.0`（2026-08-14），资产 `mold-management-arm64.apk`

### 5.1 打包 APK

在 `mold_mobile/` 目录执行：

```powershell
cd c:\Users\Administrator\mold-management\mold_mobile
powershell -ExecutionPolicy Bypass -File build_apk.ps1 --arm64
```

`build_apk.ps1` 逻辑：
1. 读取项目根 `.dev` → 提取 `SUPABASE_URL` / `SUPABASE_SECRET_KEY`
2. 调用 `C:\Users\Administrator\flutter-sdk3\flutter\bin\flutter.bat`：
   ```
   flutter build apk --release \
     --dart-define=SUPABASE_URL=$url \
     --dart-define=SUPABASE_KEY=$key \
     --target-platform=android-arm64
   ```
3. 产物：`mold_mobile/build/app/outputs/flutter-apk/app-release.apk`

> 参数：`--arm64`（默认，仅 arm64-v8a）或 `--fat`（全架构）。key 不落源码/命令历史。

### 5.2 本地验证
- 把 `app-release.apk` 安装到安卓设备测试（Supabase 同步、螺丝/冲头/牙板跳转等）
- 确认 `supabase_config.dart` 的 `String.fromEnvironment` 能读到注入值（即能连上云端）

### 5.3 发布到 GitHub Releases

```powershell
# 1. 重命名 APK（带架构标识，与上次命名一致）
Copy-Item mold_mobile\build\app\outputs\flutter-apk\app-release.apk mold-management-arm64.apk

# 2. 打 tag（新版本号，如 v0.2.0）
git add -A
git commit -m "feat(mobile): ..."
git push
git tag v0.2.0
git push origin v0.2.0

# 3. 创建 Release 并上传资产
gh release create v0.2.0 mold-management-arm64.apk ^
  --title "模具管理 v0.2.0" ^
  --notes "移动端更新说明
- 功能点1
- 功能点2"
```

### 5.4 上次发布（v0.1.0）实际记录
- 提交 `ea89b694`（移动端 Flutter 应用初版）→ 打包 arm64 → `gh release create v0.1.0 mold-management-arm64.apk --title "模具管理 v0.1.0" --notes "..."`（2026-08-14 发布）
- Release 描述示例（v0.1.0 原文）：
  > 移动端 Flutter 应用（arm64-v8a）
  > - 卡片式螺丝规格列表
  > - 全屏详情页 + 关联冲头/牙板
  > - WebDAV（坚果云）同步
  > - 库存/业务列表卡片化美化

### 5.5 ⚠️ 注意事项
1. **`.dev` 勿提交**：打包依赖它，但已 gitignore；若新 IDE 里丢失需重建
2. **打包前确认未提交改动**：当前有包装箱标签（`excel.rs`/`BoxLabel.vue`）等未提交内容，移动端打包不受影响，但建议先把标签布局迭代完一起提交
3. **app_links 修复是本机环境**：`app_links-7.2.1` 的 gradle 版本改 8.11.0 只在本机 pub cache，换机器需重做
4. **发布版本号同步**：`pubspec.yaml` 的 `version: 0.1.0+1` 记得随 Release 递增

---

## 6. 安全须知（已处理过的历史问题）

- 历史上 `.dev` 里曾有硬编码 token 被提交，已用 `git filter-branch` 重写历史（`fabd9c78` 环境变量化）
- ⚠️ 规则：**任何脚本里不要硬编码 SUPABASE token**，一律从 `.dev` 或环境变量读取
- 工作区残留清理过 stash 和 `scripts/remove_secret.py`

---

## 7. 迁移到 CodeBuddy IDE 后的第一步建议

1. 打开 `c:/Users/Administrator/mold-management` 工作区
2. 确认 `.dev` 文件还在（根目录，隐藏文件）
3. 阅读本文件，把「包装箱标签（进行中）」和「未提交改动」作为当前任务上下文
4. 可选：把 `src-tauri/src/excel.rs` 和 `src/views/BoxLabel.vue` 打开，便于直接继续布局迭代
5. 验证环境：`cd src-tauri && cargo check` + `npm run tauri`

---

## 8. 参考文档（功能说明）

统一收拢在 `docs/` 下：

- `docs/architecture-and-backup.md` — 桌面端与移动端架构、数据流、备份策略、同步时序
- `docs/features/screw-attachments.md` — 螺丝附件与标注功能实施概览
- `docs/features/punch-die-deduplication.md` — 冲头/牙板防重复设计
- `docs/features/backup-table-layout.md` / `table-column-resize.md` / `fixed-operation-columns.md` / `table-row-hover.md` / `page-dark-theme.md` — 桌面端各功能实现说明
