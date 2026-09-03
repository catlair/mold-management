# mold_mobile（Cloudflare Worker 部署目录）

> 历史说明：本目录原为 Flutter 移动端（APK/PWA）源码，已被 `mobile-web/`（Vue + TDesign 移动 Web）
> 与 `mobile-web/src-tauri/`（Tauri Android 壳）取代，Flutter 源码已于 2026-09-03 移除。
> 目录名沿用旧称，现仅承载线上边缘 Worker 部署文件。

## 内容

- `worker.js`：Cloudflare Worker 入口（域名 `cy.thefish.icu`）
  - `/api/supabase/*` Supabase REST/auth 反代（壳内与网页版统一走 CF，绕开国内直连不稳）
  - `/updates/*` 更新文件反代（APK / OTA bundle / 版本清单）
  - `/att/*` 附件私有桶鉴权读取
  - 静态资源托管 = `mobile-web/dist`（Vue 产物，见下方 wrangler 配置）
- `wrangler.toml`：Worker 配置（name=cymy-lsgl，custom domain cy.thefish.icu，
  assets 绑定 `../mobile-web/dist`）
- `cf/`：附属 Worker 工程（如 `llm_proxy`），各自独立部署

## 部署

Web 前端构建 + Worker 发布统一走根目录脚本：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/deploy-mobile-web.ps1
```

单独更新 Worker 逻辑（`worker.js`）时可直接：

```powershell
cd mold_mobile
npx wrangler deploy
```

## 注意

- 静态资源由 `mobile-web/dist` 提供，带内容哈希 immutable 长缓存；`index.html` no-cache。
- Worker 部署会以当前 `mobile-web/dist` 内容上传，请先执行前端构建再发布。
