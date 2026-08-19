# Web 移动端（PWA）PDF 浏览与缩略图改用 pdf.js

- 日期：2026-08-19
- 分支：`feat/pwa`
- 背景：8-18 上线附件上传（PDF/图片）后，Web 移动端（PWA）实测发现三处问题：
  1. **PDF 浏览失败**：Web 端用 `pdfx`（`PackagePdfViewer`/`PdfViewPinch`）渲染不可靠，白屏/卡死；安卓端能正常浏览，说明问题仅在 Web。
  2. **Web 上传无缩略图**：Web 端上传 PDF 时 `_renderAndUploadThumb` 走 `pdfx` 的 `page.render`，Web 上渲染失败被 catch 吞掉，缩略图留空（之前在安卓端查看“没有预览图”，根因是上传发生在 Web 端）。
  3. **上传类型未限制**：`FilePicker` 用了 `FileType.any`，txt 等任意文件都能上传。

## 决策（与用户确认）
- Web 端 PDF **浏览**改为 **pdf.js 前端渲染到 canvas**（可后续扩展标注/翻页自定义 UI）。
- Web 端 PDF **缩略图**也用 pdf.js 在上传时生成（与浏览同源，统一技术栈）。
- 上传类型限制为 `pdf` + 常见图片格式（`png/jpg/jpeg/gif/webp`）。
- 移动端（Android）保持 `pdfx` 不变（用户确认移动端浏览/缩略图均正常）。

## 实现要点
- `web/pdf.min.js` + `web/pdf.worker.min.js`：本地内置 pdf.js v3.11.174（UMD），避免 CDN/跨域与离线不可用。
- `web/pdfjs_helper.js`：胶水层，暴露 `pdfjsRenderInto(divId, dataUrl)`（全页渲染到指定 div 的 canvas）与 `pdfjsThumb(dataUrl, maxW)`（首页渲染为 JPEG dataURL）。`?v=` 缓存破冰已纳入 `build_pwa.ps1`。
- `web/index.html`：顺序引入 `pdf.min.js` → `pdfjs_helper.js`（defer）。
- `lib/services/web_pdf_impl.dart` + `web_pdf_stub.dart` + `web_pdf.dart`：WebPdf 条件导出，`renderInto`/`renderThumb`；非 Web 编译进 stub（保证 `dart:js` 不进入安卓构建）。
- `lib/ui/pdf_preview_web.dart` + `pdf_preview_stub.dart` + `pdf_preview.dart`：Web 端 `PdfPreviewWebWidget` 用 `HtmlElementView` + `platformViewRegistry`（`dart:ui_web`）承载 pdf.js 渲染的 canvas 容器；非 Web 编译进 stub。
- `lib/services/attachment_service.dart`：`_renderAndUploadThumb` 在 `kIsWeb` 时走 `WebPdf.renderThumb` 生成并上传缩略图，否则沿用 `pdfx`。
- `lib/ui/detail_sheet.dart`：`_viewPdf` 在 `kIsWeb` 用 `PdfPreviewWebWidget`，否则用原 `_PdfPreviewDialog`；`_pickAndUpload` 的 `FileType.any` 改为 `FileType.custom` 限定扩展名。

## 验证
- `flutter build web --release` 通过（`√ Built build/web`）。Windows 下 `flutter analyze` 对 `dart:html`/`dart:js`/`dart:ui_web` 的报错为“非 web 上下文”误报，以 web 构建为准。

## 步骤记录（时间 + git hash）
- 2026-08-19（实现）：新建 `web/pdf.min.js`、`web/pdf.worker.min.js`、`web/pdfjs_helper.js`，新增 `web_pdf*.dart`、`pdf_preview*.dart` 条件封装，改造 `attachment_service._renderAndUploadThumb`（Web 走 pdf.js 缩略图）与 `detail_sheet`（Web 用 `PdfPreviewWebWidget` + 上传类型限制），`web/index.html` 引入脚本，`build_pwa.ps1` 把 `pdf.min.js`/`pdfjs_helper.js` 纳入缓存破冰。
  - 提交哈希：**82efad5b**（`feat(web): PDF browse and thumbnail use pdf.js, restrict upload types`，15 文件，+359/-8）。
  - 打包：`build_pwa.ps1` 成功，`APP_VERSION=0.1.9-6c2426cd`，`CACHE_BUST=1787101909`，`flutter build web` 通过。
- 部署：见下方部署记录。

## 部署记录
- 2026-08-19（部署）：`wrangler deploy`（mold_mobile，worker `cymy-lsgl`）。
  - 上传 7 个新资源：`index.html`、`main.dart.js`、`pdf.min.js`、`pdf.worker.min.js`、`pdfjs_helper.js` 等。
  - 自定义域名：**https://cy.thefish.icu**（已生效，`curl` 返回 200 且 `index.html` 引用 `pdf.min.js?v=1787101909`）。
  - Worker Version ID：`cab03a6b-a40a-4e73-a317-01177169a52a`。
  - 提交哈希：**3261e9c5**（docs 记录）。
- 待用户 Web 端实测：① PDF 可正常浏览（pdf.js canvas）；② Web 上传 PDF 生成缩略图；③ txt 等类型被上传选择器拦截。
