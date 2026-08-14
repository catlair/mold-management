/// WebDAV 客户端（坚果云，HTTP Basic Auth）。
/// 协议与桌面版 SplitManifest v2 完全兼容，仅做下载方向。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';

import 'manifest.dart';

class WebDavException implements Exception {
  final String message;
  WebDavException(this.message);
  @override
  String toString() => message;
}

class WebDavClient {
  WebDavClient(this._credential) {
    _dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 120),
      headers: {
        'Authorization':
            'Basic ${base64Encode(utf8.encode('${_credential.username}:${_credential.password}'))}',
      },
    ));
  }

  final WebDavCredential _credential;
  late final Dio _dio;

  static const int maxDocumentBytes = 100 * 1024 * 1024; // 与桌面端 MAX_DOCUMENT_BYTES
  static const int maxPackageBytes = 1024 * 1024 * 1024; // 与桌面端 MAX_PACKAGE_BYTES
  static const int protocolVersion = 2; // 与桌面端 REMOTE_PROTOCOL_VERSION

  /// 远端完整 URL（base + 相对路径）。
  String remoteUrl(String path) {
    final base = _credential.url.trim();
    final normalized = base.endsWith('/') ? base : '$base/';
    return normalized + path.replaceFirst(RegExp(r'^/+'), '');
  }

  /// GET 清单：返回 (manifest, etag)。远端不存在则抛特定错误。
  Future<(SplitManifest, String?)> fetchManifest() async {
    final url = remoteUrl(_credential.remotePath);
    late Response<List<int>> resp;
    try {
      resp = await _dio.get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes),
      );
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        throw WebDavException('远端快照不存在：${_credential.remotePath}');
      }
      throw WebDavException('连接 WebDAV 失败：${_describeDio(e)}');
    }
    final bytes = resp.data ?? <int>[];
    if (bytes.length > maxDocumentBytes) {
      throw WebDavException('远端清单超过大小限制');
    }
    final etag = resp.headers.value('etag');
    final SplitManifest manifest;
    try {
      final json =
          jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      manifest = SplitManifest.fromJson(json);
    } catch (e) {
      throw WebDavException(
          '远端快照不是新版格式（可能是旧版本数据或文件损坏：$e）');
    }
    _validateManifest(manifest);
    return (manifest, etag);
  }

  /// 下载单个组件并校验 size + sha256。返回文件内容字节。
  Future<Uint8List> downloadComponent(ComponentDescriptor descriptor) async {
    final url = remoteUrl(descriptor.path);
    late Response<List<int>> resp;
    try {
      resp = await _dio.get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes),
      );
    } on DioException catch (e) {
      throw WebDavException('下载组件失败（${descriptor.path}）：${_describeDio(e)}');
    }
    final bytes = Uint8List.fromList(resp.data ?? <int>[]);
    if (bytes.length != descriptor.size) {
      throw WebDavException('组件大小不符「${descriptor.path}」');
    }
    final sha = sha256Hex(bytes);
    if (sha != descriptor.sha256) {
      throw WebDavException('组件 SHA-256 校验失败「${descriptor.path}」');
    }
    return bytes;
  }

  void _validateManifest(SplitManifest m) {
    if (m.format != 'mold-management-webdav-split' ||
        m.version != protocolVersion) {
      throw WebDavException('远端清单格式或版本无效');
    }
    for (final d in [m.config, m.document, m.attachments]) {
      if (d.path.trim().isEmpty ||
          d.sha256.length != 64 ||
          d.path.contains('\\') ||
          d.path.contains('?') ||
          d.path.contains('#') ||
          d.path.contains('%')) {
        throw WebDavException('远端清单包含无效组件路径或哈希');
      }
    }
  }

  String _describeDio(DioException e) {
    final code = e.response?.statusCode;
    if (code == 401 || code == 403) {
      return '认证失败（$code），请检查账号与应用密码';
    }
    if (code != null) return 'HTTP $code';
    return e.message ?? '网络错误';
  }
}

/// 文件 SHA-256（hex，小写）。
String sha256Hex(List<int> bytes) {
  return crypto.sha256.convert(bytes).toString();
}
