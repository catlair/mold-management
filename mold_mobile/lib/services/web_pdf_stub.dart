import 'dart:typed_data';

/// 非 Web 平台占位：WebPdf 仅 Web 支持（避免 dart:js 进入移动端构建）。
class WebPdf {
  static Future<void> renderInto(String divId, Uint8List bytes,
      {double scale = 1.6}) async {
    throw UnsupportedError('WebPdf 仅支持 Web 平台');
  }

  static Future<Uint8List?> renderThumb(Uint8List bytes, {double width = 320}) async {
    return null;
  }
}
