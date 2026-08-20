import 'package:flutter/widgets.dart';

/// 非 Web 占位（移动端不会调用，PdfPreviewWebWidget 仅在 Web 分支使用）。
class PdfPreviewWebWidget extends StatelessWidget {
  final String url;
  final String thumbUrl;
  final Widget loader;
  final Widget errorFallback;

  const PdfPreviewWebWidget({
    super.key,
    required this.url,
    this.thumbUrl = '',
    required this.loader,
    required this.errorFallback,
  });

  @override
  Widget build(BuildContext context) => loader;
}
