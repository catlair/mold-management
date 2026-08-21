import 'dart:async';
import 'dart:typed_data';
import 'dart:ui_web';

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import '../services/attachment_service.dart';
import '../services/web_pdf.dart';

/// Web 端 PDF 预览：用 pdf.js 把各页渲染到 canvas，置于 HtmlElementView 容器中。
/// 比 pdfx 的 Web 渲染更稳定，且便于后续扩展标注 / 翻页等自定义 UI。
class PdfPreviewWebWidget extends StatefulWidget {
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
  State<PdfPreviewWebWidget> createState() => _PdfPreviewWebWidgetState();
}

class _PdfPreviewWebWidgetState extends State<PdfPreviewWebWidget> {
  bool _ready = false;
  Object? _error;
  static int _seq = 0;
  late final String _viewType;
  late final web.HTMLDivElement _container;

  @override
  void initState() {
    super.initState();
    _viewType = 'pdfjs-view-${++_seq}';
    _container = web.HTMLDivElement()
      ..id = _viewType
      ..style.width = '100%'
      ..style.height = '100%'
      // overflow 必须可滚动：多页 PDF 内容超高时，即使 JS 手势未生效，
      // 浏览器原生滚动（滚轮/触屏滑动）也能翻页浏览，避免看起来像单张图片。
      ..style.overflow = 'auto'
      ..style.backgroundColor = '#0f1729';
    // 注册后 HtmlElementView 会立即把 _container 挂到 DOM，
    // 这样 pdf.js 才能用 getElementById 找到并渲染。
    // 注意：手势（双指缩放/单指拖动/滚轮）由 JS 侧 pdfjs_helper.js 处理，
    // Flutter 的 GestureDetector 收不到 HtmlElementView 上的 DOM 指针事件。
    platformViewRegistry.registerViewFactory(_viewType, (viewId) => _container);
    _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await AttachmentService.instance.downloadBytes(widget.url);
      if (!mounted) return;
      if (bytes.isEmpty) {
        setState(() => _error = '文件为空');
        return;
      }
      // 超时保护：pdf.js 渲染大文件可能很慢甚至卡住，超时则显示错误兜底，
      // 避免一直停留在缩略图（看起来像"点击 PDF 放出一张图片"）。
      await _renderWithTimeout(bytes);
      if (!mounted) return;
      setState(() => _ready = true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
    }
  }

  Future<void> _renderWithTimeout(Uint8List bytes) async {
    final completer = Completer<void>();
    // 渲染完成后置位，供超时检测使用。
    var done = false;
    unawaited(WebPdf.renderInto(_viewType, bytes, scale: 1.6).then((_) {
      done = true;
      if (completer.isCompleted) return;
      completer.complete();
    }).catchError((e) {
      done = true;
      if (!completer.isCompleted) completer.completeError(e);
    }));
    // 45 秒超时：大 PDF 解析失败/卡住时给用户明确反馈。
    final timer = Timer(const Duration(seconds: 45), () {
      if (!done && !completer.isCompleted) {
        completer.completeError('PDF 解析超时，请重试');
      }
    });
    try {
      await completer.future;
    } finally {
      timer.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final showThumb = !_ready && _error == null && widget.thumbUrl.isNotEmpty;
    return Stack(
      children: [
        HtmlElementView(viewType: _viewType),
        // 解析完成前：清晰显示已生成的缩略图，仅底部加轻量加载提示，不遮挡画面
        if (showThumb)
          Positioned.fill(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.network(
                  widget.thumbUrl,
                  fit: BoxFit.contain,
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    color: Colors.black54,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        ),
                        SizedBox(width: 8),
                        Text('正在加载 PDF…',
                            style:
                                TextStyle(color: Colors.white, fontSize: 12)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (!_ready && _error == null && widget.thumbUrl.isEmpty)
          Container(color: const Color(0xFF0f1729), child: widget.loader),
        if (_error != null)
          Container(
              color: const Color(0xFF0f1729), child: widget.errorFallback),
      ],
    );
  }
}
