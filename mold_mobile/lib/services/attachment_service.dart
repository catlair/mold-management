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
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_service.dart';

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
    // 1. 上传二进制到 Storage
    await client.storage.from(kAttachmentBucket).uploadBinary(
      _storagePath(screwSpecId, id),
      bytes,
      fileOptions: FileOptions(contentType: mime, upsert: true),
    );
    // 2. upsert 元数据
    final meta = ScrewAttachmentMeta(
      id: id,
      screwSpecId: screwSpecId,
      displayName: displayName ?? fileName,
      fileName: fileName,
      mimeType: mime,
      size: bytes.length,
      relativePath: _storagePath(screwSpecId, id),
      sortOrder: 0,
      createdAt: DateTime.now().toIso8601String(),
    );
    await client.from('attachments_meta').upsert(meta.toJson());
    return meta;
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

  /// 删除附件（二进制 + 元数据）。
  Future<void> delete(ScrewAttachmentMeta meta) async {
    if (!_ready) throw Exception('未登录或云端不可用');
    await Supabase.instance.client.storage
        .from(kAttachmentBucket)
        .remove([meta.relativePath]);
    await Supabase.instance.client
        .from('attachments_meta')
        .delete()
        .eq('id', meta.id);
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
