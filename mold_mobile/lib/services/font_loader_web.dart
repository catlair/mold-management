/// 中文字体加载（Web/PWA 平台实现）。
///
/// 字体文件（simhei.woff2）由 CF 同源托管（build/web/fonts/，worker 静态资源），
/// 启动时 fetch 字节并用 [FontLoader] 注册为 `SimHei` 字体族，
/// 供全局 `fontFamilyFallback` 使用：英文继续用打包的 Roboto，
/// 中文回退到 SimHei，不打包进产物、不依赖 gstatic 第三方 CDN。
///
/// 该文件仅在 Web 平台被条件导入（见 font_loader.dart），
/// 因此可以安全使用 dart:js_interop / package:web。
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

class CjkFontLoader {
  CjkFontLoader._();
  static final CjkFontLoader instance = CjkFontLoader._();

  static const String _fontFamily = 'SimHei';
  static const String _fontUrl = 'fonts/simhei.woff2';

  bool _loaded = false;

  /// 是否已加载成功。
  bool get isLoaded => _loaded;

  /// 注册的中文字体族名（供 TextStyle.fontFamilyFallback 使用）。
  String get fontFamily => _fontFamily;

  /// 加载并注册中文字体。仅 Web 生效；非 Web 直接返回。
  Future<void> load() async {
    if (_loaded || !kIsWeb) return;
    try {
      // 慢网络下 3.3MB 字体可能数十秒，超时放弃（回退系统字体），绝不阻塞启动
      final response = await web.window.fetch(_fontUrl.toJS).toDart
          .timeout(const Duration(seconds: 12));
      if (!response.ok) {
        throw Exception('fetch $_fontUrl -> HTTP ${response.status}');
      }
      final buffer = await response.arrayBuffer().toDart
          .timeout(const Duration(seconds: 12));
      final bytes = buffer.toDart.asUint8List();
      final loader = FontLoader(_fontFamily)
        ..addFont(Future.value(
          ByteData.sublistView(bytes),
        ));
      await loader.load();
      _loaded = true;
      // ignore: avoid_print
      print('CJK font loaded: $_fontFamily (${bytes.length} bytes)');
    } catch (e) {
      // ignore: avoid_print
      print('CJK font load failed (fallback to system): $e');
    }
  }
}
