/// 非 Web 平台（APK/iOS）实现：无 Web 字体加载机制，提供 no-op 实现，
/// 保持与 Web 版 [CjkFontLoader] 相同的接口（避免 dart:js_interop 在非 Web 编译失败）。
library;

class CjkFontLoader {
  CjkFontLoader._();
  static final CjkFontLoader instance = CjkFontLoader._();

  static const String _fontFamily = 'SimHei';

  bool get isLoaded => false;

  String get fontFamily => _fontFamily;

  Future<void> load() async {}
}
