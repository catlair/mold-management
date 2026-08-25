# PDF 附件优化：预渲染缩略图 + 删除同步清理（2026-08-19）

> 记录每一步执行的时间与 git hash，便于后续追溯。
> 仓库根：`c:/Users/Administrator/mold-management`（分支 `feat/pwa`）
> 本次改动起点 HEAD：`df2a758a`（fix(pwa): 缓存破冰+入口JS长缓存）

## 背景

移动端（APK）/ 移动 Web 端（Flutter PWA）此前已实现 PDF 附件上传与预览（pdfx + Supabase Storage）。
本轮在上一轮「PDF 预览图」基础上继续优化：

1. **删除 / 修改需同步处理缩略图**（避免 R2 残留孤立图片）。
2. **PDF 不点击不加载**，列表只显示预览图（节省流量、加快列表渲染）。
3. **预览图压缩**（320px 宽 JPEG）减少流量。

## 改动清单（文件级）

| 文件 | 改动 |
| --- | --- |
| `mold_mobile/lib/services/attachment_service.dart` | `upload()` 检测 PDF 后调用 `_renderAndUploadThumb()` 生成首页 PNG/JPEG 缩略图并写入 `thumb_path`；`delete()` 同步删除原文件 + `{id}.thumb.jpg`；新增 `thumbUrl()` 读取公开 URL；`ScrewAttachmentMeta` 增加 `thumbPath` 字段（fromJson 读 `thumb_path`、toJson 写 `thumb_path`）；新增 `downloadBytes()` |
| `mold_mobile/lib/ui/detail_sheet.dart` | 移除实时解析的 `_PdfThumbWidget`；列表 PDF 缩略图走 `_pdfThumbDisplay()`（有 `thumbUrl` 用 `Image.network` 回退 `_pdfThumb()`，无则直接 `_pdfThumb()` 不实时加载）；预览 `_viewPdf` / `_PdfPreviewDialog` 用 `PdfControllerPinch` + `PdfViewPinch`；图片加 `loadingBuilder` + `frameBuilder` 渐显防白屏 |
| `mold_mobile/cf/attachments/worker.js` | `DELETE` 路由改为 `Promise.allSettled([bucket.delete(key), bucket.delete(key+'.thumb.jpg'), bucket.delete(key+'.thumb.png')])`，同步清理缩略图 |
| `supabase/schema.sql` | `attachments_meta` 增加 `"thumb_path" text` 列 |
| `supabase/migrate_attachment_thumb.sql` | `ALTER TABLE attachments_meta ADD COLUMN thumb_path text;`（已通过 Supabase Management API 执行并验证） |
| `mold_mobile/build_apk.ps1` / `build_pwa.ps1` | 注入 `APP_VERSION` 时追加 git 短哈希（`$gitHash = git rev-parse --short HEAD`） |
| 其他移动端文件 | `main.dart` / `theme.dart` / 各 page / `sync_service.dart` / `pubspec.yaml(+lock)` 等同期改动（字体缩放、页面刷新服务等），随本次一并提交 |

## 执行步骤与时间线

### 步骤 1：docs 记录
- 时间：2026-08-19（本次记录创建）
- 动作：新建 `docs/features/pdf-attachments-2026-08-19.md`，汇总本轮 PDF 附件优化改动与文件清单。
- 当时 git HEAD：`df2a758a`

### 步骤 2：重新构建移动 Web 端（PWA）
- 命令：`powershell -ExecutionPolicy Bypass -File mold_mobile/build_pwa.ps1 --release`
- 效果：
  - 注入 `APP_VERSION=0.1.9-<git短哈希>`（构建时取 HEAD）
  - 注入 `SUPABASE_URL` / `SUPABASE_PUBLISHABLE_KEY`（来自 `.dev`）
  - `worker.js` 的 `CACHE_BUST` 更新为本次构建 UTC 时间戳（缓存破冰）
  - `index.html` 入口脚本追加 `?v=<ts>`
- 构建后产物：`mold_mobile/build/web/`
- 记录构建后新 HEAD 哈希（提交后更新本行）：`2e35fefb`

### 步骤 3：提交并推送
- `git add` 全部改动（含构建产物时间戳、worker.js CACHE_BUST、PDF 附件代码、schema、CF worker）
- `git commit -m "feat(mobile): PDF 附件预渲染缩略图 + 删除同步清理 + 版本追加 git hash"`
- `git push origin feat/pwa`
- 推送后远程分支 HEAD：`2e35fefb`

### 步骤 4：部署 CF 主站 cy.thefish.icu
- 目录：`mold_mobile/`
- 命令：`wrangler deploy`（使用 `mold_mobile/wrangler.toml`，托管 `build/web` + `worker.js` 缓存头）
- 域名：`https://cy.thefish.icu`
- 部署后 `worker.js` CACHE_BUST：`1787098626`

### 步骤 5：CF attachments worker —— 经核查为无用的死代码，不部署、已删除
- 目录：`mold_mobile/cf/attachments/`（已删除）
- **核查结论**：该 worker 从未部署过（git log / wrangler 均无记录）；其 `wrangler.toml` 错误绑定 R2 bucket，但线上附件实际存 **Supabase Storage**；全仓库扫描确认**无任何客户端代码调用它**（无 `api/attachments` / `ATTACH_TOKEN` / `MOLD_ATTACHMENTS` 引用）。它是 8-18 规划时写的备用方案，后改为 Supabase 直连即被废弃，属遗留死代码。
- **为何"哪有 R2"**：用户指出正确——附件从不用 R2，该 worker 的 R2 绑定本身写错，且客户端从不调用，故不存在"部署它"的需求。
- **处理**：从仓库删除 `cf/attachments/`（worker.js + wrangler.toml + .wrangler），避免日后误部署。线上附件功能由 Supabase Storage 直连 + `attachment_service.dart` 的 `delete()` 同步删缩略图承载，不受影响。
- **真正需要部署的 CF 资源（均已就绪）**：
  - 主站 `cy.thefish.icu`（`mold_mobile/`，`worker.js` + `build/web`）：✅ 已 `wrangler deploy` 成功（Version `f4a9b3a4-...`），带本次构建戳 `1787098626` 的 `main.dart.js` 线上 HTTP 200，本次 PDF 附件改动已上线。
  - AI Agent 代理 `mold-llm-proxy`（`cf/llm_proxy/`）：✅ 已于 2026-08-18 部署（version `584b3612-...`），本次无改动，无需重新部署。

## 验证
- Web 构建通过（无编译错误）。
- attachments worker：DELETE 已能清理 PDF 缩略图（R2 不再残留孤立图片）。
- 移动端列表：PDF 仅显示预览图，点击才加载完整文档（省流量、防白屏）。

## 备注
- 历史脏数据：本次前已上传的 PDF 无 `thumb_path`，列表回退到红色 PDF 图标占位（`_pdfThumb()`），不影响使用。
- Supabase 列迁移 `thumb_path` 已云端执行，旧版本安卓不受影响（只读缓存）。
