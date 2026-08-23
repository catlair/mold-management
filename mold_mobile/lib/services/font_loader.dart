/// 中文字体加载（PWA/Web 端）。
///
/// 字体文件（simhei.woff2）由 CF 同源托管（build/web/fonts/，worker 静态资源），
/// 启动时 fetch 字节并注册为 `SimHei` 字体族，供全局 `fontFamilyFallback` 使用。
///
/// 平台分流：仅 Web 加载字体；APK/iOS 无 Web 字体机制，用 no-op 实现。
/// 通过条件导出避免 dart:js_interop / package:web 进入非 Web 平台的编译。
library;

export 'font_loader_stub.dart'
    if (dart.library.js_interop) 'font_loader_web.dart';
