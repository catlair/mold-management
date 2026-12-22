# 螺丝管理

螺丝生产工厂模具出入库管理系统。**桌面端已去网络化（纯本地单机版）**：全部业务数据仅存本机，不连接任何云端/同步/更新服务。

## 桌面端技术栈

| 项 | 技术 |
|---|---|
| 框架 | Tauri 2（Rust）+ Vue 3 + TypeScript + TDesign |
| 存储 | 本机 SQLite（rusqlite，`.db` 数据文件）+ 本地 ZIP 备份 |
| AI 助手 | 用户自配 OpenAI 兼容接口直连（Key 存系统凭据库）；会话/知识库/记忆存本机 |

## 架构总览（桌面端，纯本地）

```
 Vue 3 前端（Tauri WebView）
   │  invoke（IPC）
 Rust 后端
   ├─ 本地 SQLite（唯一真源）：业务表/关联/库存汇总/操作日志/附件索引
   ├─ 本地附件目录：二进制文件 + index.json
   ├─ 本地备份：启动/退出/手动 ZIP，按份数保留
   └─ AI 助手：LLM 按用户配置地址直连（唯一允许的网络出口）
```

- **本机 SQLite 是唯一真源**；无云端同步、无 WebDAV、无自动更新、无登录。
- 数据迁移/归档走「完整数据包」（`.moldpkg`）与 Excel 导入导出（`mold-core` 核心库）。
- 其余端（移动端 `mold_mobile/` 等）未参与本轮去网络化改造，详见 `CHANGELOG.md`。

## 目录结构

```
├── src/               # 桌面端前端（Vue 3，纯本地）
├── src-tauri/         # 桌面端后端（Rust，本地 SQLite / 备份 / AI）
├── core/              # mold-core 核心计算库（Excel 导入导出逻辑单一真源）
├── mold_mobile/       # 移动端（Flutter，未参与去网络化改造）
├── supabase/          # 历史云端 schema（桌面端已不再使用）
├── scripts/           # 构建、迁移、管理脚本
├── docs/              # 架构与功能文档
├── CHANGELOG.md       # 版本更新日志
```

## 开发

### 桌面端（Tauri）

```bash
npm install
npm run dev        # 开发模式（vite + tauri）
npm run build:app  # 构建安装包（无需任何云端环境变量）
```

### 移动端（Flutter APK）

```bash
cd mold_mobile
flutter pub get
flutter run        # 开发模式
powershell -ExecutionPolicy Bypass -File build_apk.ps1 -Target arm64
```

## 文档

- `docs/architecture-and-backup.md` — 桌面端与移动端架构、数据流、备份策略、同步时序
- `docs/launch-and-build.md` — 四端构建与发布流程
- `docs/features/` — 各功能模块实施说明
- `CHANGELOG.md` — 版本更新日志

## 发布

- GitHub Releases：https://github.com/catlair/mold-management/releases
- 桌面端安装包产物：`src-tauri/target/release/bundle/`（nsis / dmg）
