# 螺丝管理

螺丝生产工厂模具出入库管理系统，双端架构 + 云端同步。

## 技术栈

| 端 | 技术 |
|---|---|
| PC 桌面端 | Tauri 2（Rust） + Vue 3 + TypeScript + TDesign（tdesign-vue-next） |
| 移动端 | Flutter（Dart），Android |
| 云端 | Supabase（PostgreSQL + PostgREST），本地 SQLite 副本 + 双写 |

## 架构总览

```
                 Supabase 云端（真源）
                业务表 + updated_at 触发器（增量同步基石）
                 ┌───────────────┬───────────────┐
                 │               │               │
            PC 桌面端        移动端 Flutter
         SQLite 副本        SQLite 副本
         WebDAV 快照        本地备份
```

- **云端是唯一真源**，双端各自维护本地 SQLite 副本。
- **同步方向**：云端 → 本地（启动增量拉取 `updated_at > 水位` + 首次全量）；本地录入 → 云端（双写，失败入 outbox 重试队列）。
- **版本号**：双端统一（见 `CHANGELOG.md`），移动端当前 v0.1.8。

## 目录结构

```
├── src/              # PC 前端（Vue 3）
├── src-tauri/        # PC 后端（Rust / Tauri 2）
├── mold_mobile/      # 移动端（Flutter）
├── supabase/         # 云端 schema 与迁移脚本
├── scripts/          # 构建、迁移、管理脚本
├── docs/             # 架构与功能文档
├── CHANGELOG.md      # 版本更新日志
```

## 开发

### PC 桌面端

```bash
npm install
npm run dev        # 开发模式（vite + tauri）
npm run build:app  # 构建安装包（需先配置 Supabase 环境变量）
```

### 移动端

```bash
cd mold_mobile
flutter pub get
flutter run        # 开发模式
# 打 APK（注入 Supabase + 版本号）：
powershell -ExecutionPolicy Bypass -File build_apk.ps1 -Target arm64
```

## 文档

- `docs/architecture-and-backup.md` — 双端架构、数据流、备份策略、同步时序
- `docs/` 下其余文档 — 各功能模块实施说明
- `CHANGELOG.md` — 版本更新日志

## 发布

- GitHub Releases：https://github.com/catlair/mold-management/releases
- 移动端 APK 产物：`dist-apk/`，发布流程见 `CHANGELOG.md` 对应版本
