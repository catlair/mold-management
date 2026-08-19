// PdfPreviewWebWidget 条件导出：Web 编译进 HtmlElementView 实现，非 Web 编译进占位。
export 'pdf_preview_stub.dart' if (dart.library.html) 'pdf_preview_web.dart';
