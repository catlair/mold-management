import 'dart:html' as html;
import 'dart:typed_data';
import 'dart:ui_web';

import 'package:flutter/material.dart';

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
  double _scale = 1.6;
  Uint8List? _bytes;
  static int _seq = 0;
  late final String _viewType;
  late final html.DivElement _container;

  @override
  void initState() {
    super.initState();
    _viewType = 'pdfjs-view-${++_seq}';
    _container = html.DivElement()
      ..id = _viewType
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.overflow = 'auto'
      ..style.backgroundColor = '#0f1729';
    // 注册后 HtmlElementView 会立即把 _container 挂到 DOM，
    // 这样 pdf.js 才能用 getElementById 找到并渲染。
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
      _bytes = bytes;
      await WebPdf.renderInto(_viewType, bytes, scale: _scale);
      if (!mounted) return;
      setState(() => _ready = true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
    }
  }

  // 改变缩放比例并重新渲染（pdf.js 按新 scale 重绘各页 canvas）。
  Future<void> _rescale(double next) async {
    if (_bytes == null) return;
    final clamped = next.clamp(0.6, 4.0);
    if (clamped == _scale) return;
    setState(() => _scale = clamped);
    await WebPdf.renderInto(_viewType, _bytes!, scale: _scale);
  }

  @override
  Widget build(BuildContext context) {
    final showThumb = !_ready && _error == null && widget.thumbUrl.isNotEmpty;
    return Stack(
      children: [
        HtmlElementView(viewType: _viewType),
        // 缩放控制（右上角，与关闭按钮错开）：放大/缩小/适应宽度
        if (_ready)
          Positioned(
            top: 4,
            left: 4,
            child: Container(
              decoration: BoxDecoration(
                color: Colors.black54, borderRadius: BorderRadius.circular(8)),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '缩小',
                    icon: const Icon(Icons.zoom_out, color: Colors.white, size: 20),
                    onPressed: () => _rescale(_scale - 0.3),
                  ),
                  Text('${_scale.toStringAsFixed(1)}x',
                      style: const TextStyle(color: Colors.white, fontSize: 12)),
                  IconButton(
                    tooltip: '放大',
                    icon: const Icon(Icons.zoom_in, color: Colors.white, size: 20),
                    onPressed: () => _rescale(_scale + 0.3),
                  ),
                  IconButton(
                    tooltip: '适应宽度',
                    icon: const Icon(Icons.fit_screen, color: Colors.white, size: 20),
                    onPressed: () => _rescale(1.6),
                  ),
                ],
              ),
            ),
          ),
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
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                        ),
                        const SizedBox(width: 8),
                        Text('正在加载 PDF…',
                            style: const TextStyle(
                                color: Colors.white, fontSize: 12)),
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
          Container(color: const Color(0xFF0f1729), child: widget.errorFallback),
      ],
    );
  }
}
