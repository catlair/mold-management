# 螺丝管理

螺丝生产工厂模具出入库管理系统，四端架构 + 云端同步。

## 技术栈

| 端 | 技术 |
|---|---|
| 桌面端 | Tauri 2（Rust）+ Vue 3 + TypeScript + TDesign |
| 移动端 | Flutter（Dart），Android APK |
| 移动 Web 端 | Vue3 + TDesign 移动 Web PWA（cy.thefish.icu，离线优先） |
| 桌面 Web 端 | Vue 3 + Supabase 直连 + Rust WASM 核心计算（cyweb.thefish.icu） |
| 云端 | Supabase（PostgreSQL + PostgREST），本地 SQLite 副本（桌面端/移动端）+ IndexedDB 持库（两端 Web） |

## 架构总览

```
              Supabase 云端（真源）
  业务表 + updated_at 触发器（增量同步基石）
   ┌──────────┬──────────┬──────────┬──────────┐
   │          │          │          │          │
 桌面端 Tauri 移动端    移动 Web 端  桌面 Web 端
 SQLite 副本 SQLite 副本 PWA(IndexedDB) Vue(IndexedDB)
 WebDAV 快照  本地备份   ServiceWorker  CF Pages
```

- **云端是唯一真源**，四端各自维护本地副本（桌面端/移动端为 SQLite，两个 Web 端为 IndexedDB）。
- **同步方向**：云端 → 本地（启动增量拉取 `updated_at > 水位` + 首次全量）；本地录入 → 云端（双写/写透，失败入 outbox 重试队列）。
- **版本号**：四端统一（见 `CHANGELOG.md`），移动端当前 v0.2.5。

## 目录结构

```
├── src/               # 桌面端（Tauri）前端 + 桌面 Web 端（Vue 3，浏览器分支）
├── src-tauri/         # 桌面端（Tauri）后端（Rust）
├── mold_mobile/       # 移动端（Flutter APK）+ 移动 Web 端（Flutter PWA）
├── supabase/          # 云端 schema 与迁移脚本
├── scripts/           # 构建、迁移、管理脚本（含 deploy-web.ps1）
├── docs/              # 架构与功能文档
├── CHANGELOG.md       # 版本更新日志
```

## 开发

### 桌面端（Tauri）

```bash
npm install
npm run dev        # 开发模式（vite + tauri）
npm run build:app  # 构建安装包（需先配置 Supabase 环境变量）
```

### 移动端（Flutter APK）

```bash
cd mold_mobile
flutter pub get
flutter run        # 开发模式
powershell -ExecutionPolicy Bypass -File build_apk.ps1 -Target arm64
```

### 移动 Web 端（Flutter PWA）

```bash
cd mold_mobile
powershell -ExecutionPolicy Bypass -File build_pwa.ps1 --release
# 部署：npx wrangler deploy（cy.thefish.icu）
```

### 桌面 Web 端（Vue PC Web）

```bash
npm install
npm run dev:web    # 开发模式（vite --mode web）
npm run build:web  # 构建生产包
# 部署：scripts/deploy-web.ps1（CF Pages，cyweb.thefish.icu）
```

## 文档

- `docs/architecture-and-backup.md` — 桌面端与移动端架构、数据流、备份策略、同步时序
- `docs/launch-and-build.md` — 四端构建与发布流程
- `docs/features/` — 各功能模块实施说明
- `CHANGELOG.md` — 版本更新日志

## 发布

- GitHub Releases：https://github.com/catlair/mold-management/releases
- 移动端 APK 产物：`dist-apk/`，发布流程见 `CHANGELOG.md` 对应版本
