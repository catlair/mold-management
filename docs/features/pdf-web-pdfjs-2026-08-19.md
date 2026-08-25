# 移动 Web 端（PWA）PDF 浏览与缩略图改用 pdf.js

- 日期：2026-08-19
- 分支：`feat/pwa`
- 背景：8-18 上线附件上传（PDF/图片）后，移动 Web 端（PWA）实测发现三处问题：
  1. **PDF 浏览失败**：移动 Web 端（PWA）用 `pdfx`（`PackagePdfViewer`/`PdfViewPinch`）渲染不可靠，白屏/卡死；安卓端能正常浏览，说明问题仅在 Web。
  2. **Web 上传无缩略图**：移动 Web 端（PWA）上传 PDF 时 `_renderAndUploadThumb` 走 `pdfx` 的 `page.render`，Web 上渲染失败被 catch 吞掉，缩略图留空（之前在安卓端查看“没有预览图”，根因是上传发生在 移动 Web 端（PWA））。
  3. **上传类型未限制**：`FilePicker` 用了 `FileType.any`，txt 等任意文件都能上传。

## 决策（与用户确认）
- 移动 Web 端（PWA） PDF **浏览**改为 **pdf.js 前端渲染到 canvas**（可后续扩展标注/翻页自定义 UI）。
- 移动 Web 端（PWA） PDF **缩略图**也用 pdf.js 在上传时生成（与浏览同源，统一技术栈）。
- 上传类型限制为 `pdf` + 常见图片格式（`png/jpg/jpeg/gif/webp`）。
- 移动端（Android）保持 `pdfx` 不变（用户确认移动端浏览/缩略图均正常）。

## 实现要点
- `web/pdf.min.js` + `web/pdf.worker.min.js`：本地内置 pdf.js v3.11.174（UMD），避免 CDN/跨域与离线不可用。
- `web/pdfjs_helper.js`：胶水层，暴露 `pdfjsRenderInto(divId, dataUrl)`（全页渲染到指定 div 的 canvas）与 `pdfjsThumb(dataUrl, maxW)`（首页渲染为 JPEG dataURL）。`?v=` 缓存破冰已纳入 `build_pwa.ps1`。
- `web/index.html`：顺序引入 `pdf.min.js` → `pdfjs_helper.js`（defer）。
- `lib/services/web_pdf_impl.dart` + `web_pdf_stub.dart` + `web_pdf.dart`：WebPdf 条件导出，`renderInto`/`renderThumb`；非 Web 编译进 stub（保证 `dart:js` 不进入安卓构建）。
- `lib/ui/pdf_preview_web.dart` + `pdf_preview_stub.dart` + `pdf_preview.dart`：移动 Web 端（PWA） `PdfPreviewWebWidget` 用 `HtmlElementView` + `platformViewRegistry`（`dart:ui_web`）承载 pdf.js 渲染的 canvas 容器；非 Web 编译进 stub。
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
- 待用户 移动 Web 端（PWA）实测：① PDF 可正常浏览（pdf.js canvas）；② Web 上传 PDF 生成缩略图；③ txt 等类型被上传选择器拦截。

## 后续修复与发布（同日）
- 2026-08-19（预览去阴影）：用户反馈点击 PDF 预览的深蓝遮罩太暗看不清缩略图。
  - 修改 `lib/ui/pdf_preview_web.dart`：`PdfPreviewWebWidget` 加载期间**清晰显示**已生成缩略图，仅底部加半透明黑条「正在加载 PDF…」+ 小转圈，不遮挡画面；解析成功（`_ready`）无缝切到完整预览。同步给非 Web 的 `pdf_preview_stub.dart` 加 `thumbUrl` 参数（否则 APK 编译失败）。
  - 提交哈希：**34cd7bff**（`fix(web): 预览去深蓝遮罩…修复 + 构建 APK`）。
- 2026-08-19（APK 体积修复 + 正确打包）：用户指出 APK 57.7MB 异常大。
  - 根因：`flutter build apk` 默认打 **fat APK**，含 x86_64 / armeabi-v7a / arm64-v8a 三套原生库（三个 `libflutter.so`+`libapp.so` ≈ 40MB 冗余）。
  - **正确做法**：必须用 `build_apk.ps1 --arm64`（注入 `.dev` 的 Supabase 配置 + `--target-platform=android-arm64`），而非裸 `flutter build apk`（裸打出的 APK 云端地址为空，装上报「没有路径 rest/v1/...」，见 docs 血泪教训）。
  - 重新打包：`build_apk.ps1 --arm64` → `build/app/outputs/flutter-apk/app-release.apk`，**20.2MB，仅 arm64-v8a**，配置已注入。
  - GitHub release `v0.1.9`：上传 `mold-management-arm64.apk`（20.2MB），并**删除**昨天误打的旧 `app-release.apk`（57.7MB fat APK）。release 现仅含正确 APK。
  - 本地临时副本 `mold_mobile/mold-management-arm64.apk` 已清理。
  - 注：App 版本仍为 `0.1.9+4`（本次仅 Web 预览优化 + 打包修正，未升版本号）。
- 2026-08-19（安卓预览也显示缩略图 + 规格参数缩放）：
  - 安卓预览缩略图根因：之前只给 Web 的 `PdfPreviewWebWidget` 加了缩略图占位，安卓端 `_PdfPreviewDialog`（pdfx `PdfViewPinch`）加载期只显示纯 loading，未显示缩略图。
  - 修改 `detail_sheet.dart`：给 `_PdfPreviewDialog` 加 `thumbUrl` 参数；加载期（非 `_done` 且无错误且 `thumbUrl` 非空）显示清晰缩略图 + 底部「正在加载 PDF…」提示，解析成功切到 `PdfViewPinch`；`_viewPdf` 安卓分支传入 `AttachmentService.instance.thumbUrl(meta)`。
  - 规格参数缩放：螺丝规格详情页「规格参数」卡片 `_specCard` 用 `InteractiveViewer`（minScale 1.0 / maxScale 4.0 / panEnabled）包裹 `_kvGrid`，支持双指放大看清公差。
  - 构建与发布：Web `flutter build web --release` 通过 + `build_pwa.ps1` 打包 + `wrangler deploy`（CACHE_BUST=1787105943，Version 94b30606）；APK `build_apk.ps1 --arm64` 重打 20.2MB 上传 GitHub release `v0.1.9`（覆盖 `mold-management-arm64.apk`）。
  - 提交哈希：**待补（见 git log feat/pwa）**。
