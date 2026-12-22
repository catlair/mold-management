# 桌面端构建与发布

## 本地开发

```bash
npm install
npm run dev        # vite + tauri 开发模式
npm run build      # 前端类型检查 + 构建
npm run build:app  # 构建安装包（nsis / dmg）
```

无需任何云端环境变量或签名密钥（纯本地单机版）。

## GitHub Actions（Windows）

`.github/workflows/build-windows.yml`：

- push 到 `main` / 手动触发：在 `windows-latest` 上 `npm ci` → `tauri-action` 构建 NSIS 安装包，并上传 artifact（保留 14 天）。
- 推送 `v*` tag：同上构建，并自动创建 GitHub Release 附带安装包。

## 版本号

- 权威源：根 `package.json` 的 `version`；由 `scripts/sync-version.mjs` 派生到 `src-tauri/tauri.conf.json`、`src-tauri/Cargo.toml`、`src-tauri/Cargo.lock`、`src/utils/version.ts`。
- `npm run version:check:desktop` 校验组内自洽；`npm run version:bump` 升 patch 号并同步各定义点。
