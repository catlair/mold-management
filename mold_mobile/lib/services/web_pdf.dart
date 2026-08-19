// WebPdf 条件导出：Web 编译进 pdf.js 实现，非 Web（Android）编译进占位实现，
// 从而保证 dart:js / dart:html 不会进入移动端构建。
export 'web_pdf_stub.dart' if (dart.library.html) 'web_pdf_impl.dart';
