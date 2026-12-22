# 螺丝管理（桌面端 · 纯本地单机版）

螺丝生产工厂模具出入库管理系统。桌面端为**纯本地应用**：所有业务数据只存本机 SQLite，
不连接任何云端/同步/更新服务，无登录；唯一网络出口是 AI 助手按用户配置直连的 LLM 接口。

## 技术栈

| 项 | 技术 |
|---|---|
| 框架 | Tauri 2（Rust）+ Vue 3 + TypeScript + TDesign |
| 存储 | 本机 SQLite（rusqlite，`.db` 数据文件）+ 本地 ZIP 备份 |
| AI 助手 | 用户自配 OpenAI 兼容接口直连（Key 存系统凭据库）；会话/知识库/记忆存本机 |

## 架构

```
 Vue 3 前端（Tauri WebView）
   │  invoke（IPC）
 Rust 后端
   ├─ 本地 SQLite（唯一真源）：业务表/关联/库存汇总/操作日志/附件索引
   ├─ 本地附件目录：二进制文件 + index.json
   ├─ 本地备份：启动/退出/手动 ZIP，按份数保留
   └─ AI 助手：LLM 按用户配置地址直连（唯一允许的网络出口）
```

- 本机 SQLite 是唯一真源；无云端同步、无 WebDAV、无自动更新、无登录。
- 数据迁移/归档走「完整数据包」（`.moldpkg`）与 Excel 导入导出（`core/` 核心库）。

## 目录结构

```
├── src/               # 前端（Vue 3）
├── src-tauri/         # 后端（Rust，本地 SQLite / 备份 / AI）
├── core/              # mold-core 核心计算库（Excel 导入导出逻辑单一真源）
├── shared/            # 桌面端共享纯工具（导出列定义、冲头命名、搜索归一化）
├── scripts/           # 构建与验证脚本
├── docs/              # 功能文档
├── .github/workflows/ # GitHub Actions：Windows 安装包构建
├── CHANGELOG.md       # 版本更新日志
```

## 开发

```bash
npm install
npm run dev        # 开发模式（vite + tauri）
npm run build      # 前端类型检查 + 构建
npm run build:app  # 构建安装包（无需任何云端环境变量）
```

## 发布

- 推送 `v*` tag 触发 GitHub Actions（`.github/workflows/build-windows.yml`）自动构建 Windows NSIS 安装包并创建 GitHub Release；
- push 到 `main` 或手动触发：构建并上传安装包 artifact（14 天保留）。
- 产物：`src-tauri/target/release/bundle/nsis/*.exe`

## 文档

- `docs/architecture-and-backup.md` — 桌面端架构与备份策略
- `docs/launch-and-build.md` — 构建与发布流程
- `docs/features/` — 功能模块说明
- `CHANGELOG.md` — 版本更新日志
