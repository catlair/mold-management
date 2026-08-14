/// SplitManifest v2 模型（与桌面端 webdav_sync.rs serde camelCase 完全一致）。
library;

class ComponentDescriptor {
  final String path;
  final int size;
  final String sha256;
  const ComponentDescriptor({
    required this.path,
    required this.size,
    required this.sha256,
  });

  factory ComponentDescriptor.fromJson(Map<String, dynamic> json) {
    return ComponentDescriptor(
      path: json['path'] as String,
      size: (json['size'] as num).toInt(),
      sha256: json['sha256'] as String,
    );
  }
}

class SplitManifest {
  final String format;
  final int version;
  final String uploadedAt;
  final ComponentDescriptor config;
  final ComponentDescriptor document;
  final ComponentDescriptor attachments;

  const SplitManifest({
    required this.format,
    required this.version,
    required this.uploadedAt,
    required this.config,
    required this.document,
    required this.attachments,
  });

  factory SplitManifest.fromJson(Map<String, dynamic> json) {
    return SplitManifest(
      format: json['format'] as String,
      version: (json['version'] as num).toInt(),
      uploadedAt: json['uploadedAt'] as String? ?? '',
      config: ComponentDescriptor.fromJson(json['config'] as Map<String, dynamic>),
      document:
          ComponentDescriptor.fromJson(json['document'] as Map<String, dynamic>),
      attachments: ComponentDescriptor.fromJson(
          json['attachments'] as Map<String, dynamic>),
    );
  }
}

/// 远端数据快照（下载结果）。
class RemoteSnapshot {
  final SplitManifest manifest;
  final String? etag;
  final Map<String, String> files; // 文件名(component path) -> 本地文件绝对路径
  final String documentPath; // 主数据库文件路径
  const RemoteSnapshot({
    required this.manifest,
    required this.etag,
    required this.files,
    required this.documentPath,
  });
}

/// WebDAV 凭据。
class WebDavCredential {
  final String url; // 如 https://dav.jianguoyun.com/dav/我的坚果云/
  final String remotePath; // 如 mold-management.moldpkg
  final String username;
  final String password;
  const WebDavCredential({
    required this.url,
    required this.remotePath,
    required this.username,
    required this.password,
  });

  bool get isValid =>
      url.trim().isNotEmpty &&
      remotePath.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.isNotEmpty;
}
