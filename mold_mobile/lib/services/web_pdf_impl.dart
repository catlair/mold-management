// Web 专用：经 JS interop 调用 web/pdfjs_helper.js（pdf.js）渲染 PDF 页面与缩略图。
// 仅 Web 编译进包；移动端走 web_pdf_stub.dart。
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

@JS('pdfjsRenderInto')
external JSPromise<JSAny?> _pdfjsRenderInto(
  JSString divId,
  JSString dataUrl,
  JSNumber scale,
);

@JS('pdfjsThumb')
external JSPromise<JSString> _pdfjsThumb(
  JSString dataUrl,
  JSNumber maxWidth,
);

/// Web 端 PDF 渲染封装（pdf.js 前端渲染，可后续扩展标注/翻页自定义 UI）。
class WebPdf {
  /// 将 PDF 全部页面渲染到指定 div（HtmlElementView 容器），供全屏预览。
  /// [scale] 控制渲染大小（缩放）。
  static Future<void> renderInto(String divId, Uint8List bytes,
      {double scale = 1.6}) async {
    final dataUrl = 'data:application/pdf;base64,${base64Encode(bytes)}';
    await _pdfjsRenderInto(divId.toJS, dataUrl.toJS, scale.toJS).toDart;
  }

  /// 渲染首页为 JPEG 缩略图字节（失败返回 null）。
  static Future<Uint8List?> renderThumb(Uint8List bytes,
      {double width = 320}) async {
    final dataUrl = 'data:application/pdf;base64,${base64Encode(bytes)}';
    final out = (await _pdfjsThumb(dataUrl.toJS, width.toJS).toDart).toDart;
    final comma = out.indexOf(',');
    if (comma < 0) return null;
    return base64Decode(out.substring(comma + 1));
  }
}
