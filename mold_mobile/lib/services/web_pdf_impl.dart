// Web 专用：经 dart:js 调用 web/pdfjs_helper.js（pdf.js）渲染 PDF 页面与缩略图。
// 仅 Web 编译进包；移动端走 web_pdf_stub.dart。
import 'dart:async';
import 'dart:convert';
import 'dart:js' as js;
import 'dart:typed_data';

/// Web 端 PDF 渲染封装（pdf.js 前端渲染，可后续扩展标注/翻页自定义 UI）。
class WebPdf {
  /// 将 PDF 全部页面渲染到指定 div（HtmlElementView 容器），供全屏预览。
  /// [scale] 控制渲染大小（缩放）。
  static Future<void> renderInto(String divId, Uint8List bytes,
      {double scale = 1.6}) async {
    final dataUrl = 'data:application/pdf;base64,${base64Encode(bytes)}';
    await _toFuture<void>(
      js.context.callMethod('pdfjsRenderInto', [divId, dataUrl, scale]),
    );
  }

  /// 渲染首页为 JPEG 缩略图字节（失败返回 null）。
  static Future<Uint8List?> renderThumb(Uint8List bytes, {double width = 320}) async {
    final dataUrl = 'data:application/pdf;base64,${base64Encode(bytes)}';
    final out = await _toFuture<String>(
      js.context.callMethod('pdfjsThumb', [dataUrl, width]),
    );
    final comma = out.indexOf(',');
    if (comma < 0) return null;
    return base64Decode(out.substring(comma + 1));
  }
}

/// 把 JS Promise 转成 Dart Future（不依赖 dart:js_util）。
Future<T> _toFuture<T>(dynamic promise) {
  final completer = Completer<T>();
  final p = js.JsObject.fromBrowserObject(promise);
  p.callMethod('then', <Object>[
    (result) => completer.complete(result as T),
    (error) => completer.completeError(error),
  ]);
  return completer.future;
}
