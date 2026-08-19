/// 附件服务（移动端/PWA）：螺丝规格图纸/文件的云端上传与元数据管理。
///
/// 对齐 PC 端约定：
///   - Storage bucket: mold-attachments
///   - 对象路径: {screwSpecId}/{attachmentId}
///   - 元数据表: attachments_meta（字段见下）
///
/// 存储策略：二进制存 Supabase Storage，元数据存 attachments_meta 表（跨端共享）。
/// 鉴权：PWA 用已登录 JWT（RLS 放行 authenticated）；非 Web 用 secret key 直连。
library;

import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:pdfx/pdfx.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_service.dart';
import 'web_pdf.dart';

const String kAttachmentBucket = 'mold-attachments';

/// 附件元数据（对齐 PC 端 attachments::ScrewAttachment）。
class ScrewAttachmentMeta {
  final String id;
  final String screwSpecId;
  final String displayName;
  final String fileName;
  final String mimeType;
  final int size;
  final String relativePath;
  final List<Map<String, dynamic>> annotations;
  final int sortOrder;
  final String createdAt;
  final String thumbPath;

  const ScrewAttachmentMeta({
    required this.id,
    required this.screwSpecId,
    required this.displayName,
    required this.fileName,
    required this.mimeType,
    required this.size,
    required this.relativePath,
    this.annotations = const [],
    this.sortOrder = 0,
    required this.createdAt,
    this.thumbPath = '',
  });

  factory ScrewAttachmentMeta.fromJson(Map<String, dynamic> j) =>
      ScrewAttachmentMeta(
        id: '${j['id'] ?? ''}',
        screwSpecId: '${j['screwSpecId'] ?? ''}',
        displayName: '${j['displayName'] ?? ''}',
        fileName: '${j['fileName'] ?? ''}',
        mimeType: '${j['mimeType'] ?? ''}',
        size: _toInt(j['size']),
        relativePath: '${j['relativePath'] ?? ''}',
        annotations: (j['annotations'] is List)
            ? (j['annotations'] as List)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList()
            : const [],
        sortOrder: _toInt(j['sortOrder']),
        createdAt: '${j['createdAt'] ?? ''}',
        thumbPath: '${j['thumb_path'] ?? ''}',
      );

  static int _toInt(dynamic v) {
    if (v is int) return v;
    return int.tryParse('$v') ?? 0;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'screwSpecId': screwSpecId,
        'displayName': displayName,
        'fileName': fileName,
        'mimeType': mimeType,
        'size': size,
        'relativePath': relativePath,
        'annotations': annotations,
        'sortOrder': sortOrder,
        'createdAt': createdAt,
        'thumb_path': thumbPath,
      };
}

class AttachmentService {
  AttachmentService._();
  static final AttachmentService instance = AttachmentService._();

  bool get _ready => AuthService.instance.isLoggedIn;

  /// 生成附件 ID（与 PC 端格式一致：att-<毫秒>-<随机>）。
  String _newId() => 'att-${DateTime.now().millisecondsSinceEpoch}-${_rand()}';

  String _rand() {
    final r = DateTime.now()
        .microsecondsSinceEpoch
        .toString()
        .split('')
        .reversed
        .take(6)
        .join();
    return r.isEmpty ? '000000' : r;
  }

  /// Storage 对象路径：{screwSpecId}/{attachmentId}
  String _storagePath(String screwSpecId, String attachmentId) =>
      '$screwSpecId/$attachmentId';

  /// 上传附件（二进制 + 元数据）。返回生成的元数据。
  /// 若为 PDF，会额外渲染首页为压缩 JPEG 缩略图上传到同 bucket（{id}.thumb.jpg），
  /// 并将相对路径写入 thumb_path，列表页可直接加载，免去实时解析。
  Future<ScrewAttachmentMeta> upload({
    required String screwSpecId,
    required Uint8List bytes,
    required String fileName,
    String? mimeType,
    String? displayName,
  }) async {
    if (!_ready) throw Exception('未登录或云端不可用');
    final client = Supabase.instance.client;
    final id = _newId();
    final mime = mimeType ?? _guessMime(fileName);
    final basePath = _storagePath(screwSpecId, id);
    final isPdf = mime.toLowerCase().contains('pdf') ||
        fileName.toLowerCase().endsWith('.pdf');
    // 1. 上传二进制到 Storage
    await client.storage.from(kAttachmentBucket).uploadBinary(
      basePath,
      bytes,
      fileOptions: FileOptions(contentType: mime, upsert: true),
    );
    // 2. PDF：预渲染首页缩略图（失败不阻断主流程，thumbPath 留空回退实时解析）
    String thumbRel = '';
    if (isPdf) {
      try {
        thumbRel = await _renderAndUploadThumb(screwSpecId, id, bytes);
      } catch (_) {
        thumbRel = '';
      }
    }
    // 3. upsert 元数据
    final meta = ScrewAttachmentMeta(
      id: id,
      screwSpecId: screwSpecId,
      displayName: displayName ?? fileName,
      fileName: fileName,
      mimeType: mime,
      size: bytes.length,
      relativePath: basePath,
      sortOrder: 0,
      createdAt: DateTime.now().toIso8601String(),
      thumbPath: thumbRel,
    );
    await client.from('attachments_meta').upsert(meta.toJson());
    return meta;
  }

  /// 渲染 PDF 首页为压缩 JPEG 缩略图并上传到 {screwSpecId}/{attachmentId}.thumb.jpg。
  /// 采用有损压缩 + 较小尺寸，显著降低流量（列表仅 76px 显示）。
  /// 返回相对路径；任意失败返回空串。
  Future<String> _renderAndUploadThumb(
      String screwSpecId, String attachmentId, Uint8List pdfBytes) async {
    // Web 端：pdfx 的 canvas 渲染不可靠，改用 pdf.js 前端渲染首页缩略图。
    if (kIsWeb) {
      try {
        final thumb = await WebPdf.renderThumb(pdfBytes, width: 320);
        if (thumb != null && thumb.isNotEmpty) {
          final thumbPath =
              '${_storagePath(screwSpecId, attachmentId)}.thumb.jpg';
          await Supabase.instance.client.storage
              .from(kAttachmentBucket)
              .uploadBinary(
                thumbPath,
                thumb,
                fileOptions: const FileOptions(
                    contentType: 'image/jpeg', upsert: true),
              );
          return thumbPath;
        }
      } catch (_) {
        return '';
      }
      return '';
    }
    // 移动端：沿用 pdfx 原生渲染（Android 上稳定）。
    final doc = await PdfDocument.openData(pdfBytes);
    try {
      final page = await doc.getPage(1);
      try {
        // 固定宽度渲染，按比例算高；比原 600px PNG 小很多（JPEG 有损压缩）。
        const w = 320.0;
        final h = (w * page.height / page.width).clamp(160.0, 1200.0);
        final img = await page.render(
          width: w,
          height: h,
          format: PdfPageImageFormat.jpeg,
          backgroundColor: '#FFFFFF',
        );
        final bytes = img?.bytes;
        if (bytes == null || bytes.isEmpty) return '';
        final thumbPath = '${_storagePath(screwSpecId, attachmentId)}.thumb.jpg';
        await Supabase.instance.client.storage
            .from(kAttachmentBucket)
            .uploadBinary(
              thumbPath,
              bytes,
              fileOptions: const FileOptions(
                  contentType: 'image/jpeg', upsert: true),
            );
        return thumbPath;
      } finally {
        await page.close();
      }
    } finally {
      await doc.close();
    }
  }

  /// 列出某螺丝的全部附件（按 sortOrder 排序）。
  Future<List<ScrewAttachmentMeta>> listForScrew(String screwSpecId) async {
    if (!_ready) return const [];
    final rows = await Supabase.instance.client
        .from('attachments_meta')
        .select()
        .eq('screwSpecId', screwSpecId)
        .order('sortOrder', ascending: true);
    return rows
        .map((e) => ScrewAttachmentMeta.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// 下载附件二进制。
  Future<Uint8List> download(ScrewAttachmentMeta meta) async {
    if (!_ready) throw Exception('未登录或云端不可用');
    return Supabase.instance.client.storage
        .from(kAttachmentBucket)
        .download(meta.relativePath);
  }

  /// 获取公开下载 URL（bucket public，可直接打开）。
  String publicUrl(ScrewAttachmentMeta meta) {
    if (!_ready) return '';
    return Supabase.instance.client.storage
        .from(kAttachmentBucket)
        .getPublicUrl(meta.relativePath);
  }

  /// 获取 PDF 缩略图公开 URL（无 thumbPath 时返回空串）。
  String thumbUrl(ScrewAttachmentMeta meta) {
    if (!_ready || meta.thumbPath.isEmpty) return '';
    return Supabase.instance.client.storage
        .from(kAttachmentBucket)
        .getPublicUrl(meta.thumbPath);
  }

  /// 从公开 URL 下载原始字节（供 PDF 预览等场景使用，无需登录鉴权）。
  Future<Uint8List> downloadBytes(String url) async {
    final resp = await http.get(Uri.parse(url));
    if (resp.statusCode != 200) {
      throw Exception('下载失败：HTTP ${resp.statusCode}');
    }
    return resp.bodyBytes;
  }

  /// 删除附件（二进制 + 缩略图 + 元数据），缩略图缺失不阻断删除主流程。
  Future<void> delete(ScrewAttachmentMeta meta) async {
    if (!_ready) throw Exception('未登录或云端不可用');
    final client = Supabase.instance.client;
    final paths = <String>[meta.relativePath];
    if (meta.thumbPath.isNotEmpty) paths.add(meta.thumbPath);
    try {
      await client.storage.from(kAttachmentBucket).remove(paths);
    } catch (_) {
      // 二进制/缩略图删除失败不阻断元数据删除
    }
    await client.from('attachments_meta').delete().eq('id', meta.id);
  }

  String _guessMime(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.bmp')) return 'image/bmp';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.svg')) return 'image/svg+xml';
    if (lower.endsWith('.txt')) return 'text/plain';
    return 'application/octet-stream';
  }
}
