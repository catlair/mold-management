# 螺丝管理

螺丝生产工厂模具出入库管理系统，四端架构 + 云端同步。

> **⚠️ 桌面端已去网络化（2026-11-24，纯本地单机版）**：桌面端（`src/` + `src-tauri/`）不再连接
> Supabase 云端 / WebDAV / 更新服务器，本机 SQLite 是唯一真源，无登录；唯一网络出口是
> AI 助手按用户配置直连的 LLM 接口。下文云端架构描述适用于移动 App / 移动 Web / 桌面 Web 端。

## 技术栈

| 端 | 技术 |
|---|---|
| 桌面端 | Tauri 2（Rust）+ Vue 3 + TypeScript + TDesign，**纯本地**（SQLite 唯一真源） |
| 移动 App（Android） | Tauri 2 壳 + Vue3 移动 Web 前端（`mobile-web/src-tauri`） |
| 移动 Web 端 | Vue3 + TDesign 移动 Web PWA（`mobile-web`，cy.thefish.icu，离线优先） |
| 桌面 Web 端 | Vue 3 + Supabase 直连 + Rust WASM 核心计算（pc.cy.thefish.icu，备用 cyweb.thefish.icu） |
| 云端 | Supabase（PostgreSQL + PostgREST），IndexedDB 持库（Web/移动端） |

> 历史：Flutter 移动端（APK/PWA）已于 2026-09-03 退役，详见 `docs/mobile-stack-2026-09-03.md`。

## 架构总览

```
              Supabase 云端（真源）
  业务表 + updated_at 触发器（增量同步基石）
   ┌──────────┬──────────┬──────────┬──────────┐
   │          │          │          │          │
 桌面端 Tauri 移动App    移动Web端  桌面 Web 端
 SQLite 副本 IndexedDB   IndexedDB  IndexedDB
 WebDAV 快照 (Tauri壳)   Vue PWA   Vue(pc.cy)
```

- **云端是唯一真源**，各端维护本地副本（桌面端为 SQLite，Web/移动端为 IndexedDB）。
- **同步方向**：云端 → 本地（启动增量拉取 `updated_at > 水位` + 首次全量）；本地录入 → 云端（写透，失败入 outbox 重试队列）。
- **版本号 = 一个全局递增序列，分端分发**（见 `CHANGELOG.md`、`docs/launch-and-build.md`）：
  发布（= 实际交付）某一端时，该端取**「全局最新 + 1」**（全局最新 = 各端当前版本的最大值）；
  **没参与本次发布的端保持原号**，所以各端号可以不同 —— 多端同时发布则共用同一个新号。
  每端内部（一份前端 + 一个壳 + 锁文件等 5 个定义点）由 `scripts/sync-version.mjs` 派生同步，
  `npm run version:check` 保证**每一端各自组内自洽**；升号用 `npm run version:bump[:mobile|:all]`。
  号只在发布时前进，**不因为另一端号更小就去补号，也不因此重新打包**。当前：桌面端 v0.2.44 / 移动端 v0.2.44。
- 移动端登录/同步统一走 CF 代理（`cy.thefish.icu/api/supabase`），不直连 `supabase.co`。

## 目录结构

```
├── src/               # 桌面端（Tauri）前端 + 桌面 Web 端（Vue 3，浏览器分支）
├── src-tauri/         # 桌面端（Tauri）后端（Rust）
├── mobile-web/        # 移动 Web 端（Vue PWA）+ 移动 App 前端；src-tauri/ = Tauri Android 壳；
│                      #   worker/ = Cloudflare Worker 部署（worker.js/wrangler.toml）
├── supabase/          # 云端 schema 与迁移脚本
├── scripts/           # 构建、迁移、管理脚本（含部署/发版脚本）
├── docs/              # 架构与功能文档（移动端权威见 docs/mobile-stack-2026-09-03.md）
├── CHANGELOG.md       # 版本更新日志
```

## 开发

### 桌面端（Tauri）

```bash
npm install
npm run dev        # 开发模式（vite + tauri）
npm run build:app  # 构建安装包（需先配置 Supabase 环境变量）
```

### 移动端（Vue PWA / Tauri Android，`mobile-web/`）

```bash
cd mobile-web
npm run dev          # 移动 Web 开发（vite --mode web，127.0.0.1:5175）
npm run build        # 构建移动 Web PWA
npm run build:tauri  # 构建 App 前端（--mode tauri，读 .env.web）
# Android 签名 APK 与发布脚本见 scripts/ 与 docs/mobile-stack-2026-09-03.md
```

### 桌面 Web 端（Vue PC Web）

```bash
npm install
npm run dev:web    # 开发模式（vite --mode web）
npm run build:web  # 构建生产包
# 部署：scripts/deploy-web.ps1（CF Pages，pc.cy.thefish.icu）
```

## 文档

- `docs/mobile-stack-2026-09-03.md` — 移动端技术栈与发布（现行权威，含 Flutter 退役说明）
- `docs/architecture-and-backup.md` — 桌面端与移动端架构、数据流、备份策略、同步时序
- `docs/launch-and-build.md` — 各端构建与发布流程
- `docs/features/` — 各功能模块实施说明
- `CHANGELOG.md` — 版本更新日志

## 发布

- GitHub Releases：https://github.com/catlair/mold-management/releases
- 移动 App APK 与热更包经 `scripts/publish-mobile-tauri.ps1` / `publish-hot-update.ps1` 发布，
  App 内「检查更新」可直接发现并下载（见 docs/mobile-stack-2026-09-03.md）
