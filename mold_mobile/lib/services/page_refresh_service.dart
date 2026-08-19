/// 强制刷新页面（跨平台条件导出入口）。
///
/// 两个不同的实现：
///   - Web 平台：page_refresh_service_web.dart
///     （用 window.location.reload()，绕过浏览器 HTTP 缓存重新加载前端；
///      index.html 为 no-cache、入口 JS 经 302 破冰指向新 ?v= 戳，可拿到最新包）
///   - io 平台（原生 App）：page_refresh_service_io.dart
///     （原生无 SW/HTTP 缓存问题，做轻量软重绘即可）
library;

export 'page_refresh_service_io.dart'
    if (dart.library.js_interop) 'page_refresh_service_web.dart';
