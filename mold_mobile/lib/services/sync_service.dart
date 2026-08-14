/// 同步编排服务：下载 SplitManifest 三组件 → 校验 → 落盘 → 重开数据库。
/// 凭据与同步状态均存 shared_preferences（应用私有目录；不用 flutter_secure_storage，
/// 其 native 依赖需 CMake 编译，本机构建环境不可用）。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/db_service.dart';
import 'manifest.dart';
import 'webdav_client.dart';

class SyncResult {
  final SplitManifest manifest;
  final String? etag;
  final DateTime syncedAt;
  const SyncResult({
    required this.manifest,
    required this.etag,
    required this.syncedAt,
  });
}

class SyncService {
  SyncService._();
  static final SyncService instance = SyncService._();

  static const _kUrl = 'webdav_url';
  static const _kRemotePath = 'webdav_remote_path';
  static const _kUsername = 'webdav_username';
  static const _kPassword = 'webdav_password';
  static const _kLastSync = 'last_sync_at';
  static const _kLastEtag = 'last_etag';

  Future<SharedPreferences> get _sp => SharedPreferences.getInstance();

  /// 读取已保存凭据；无则返回 null。
  Future<WebDavCredential?> loadCredential() async {
    final sp = await _sp;
    final url = sp.getString(_kUrl);
    final remotePath = sp.getString(_kRemotePath);
    final username = sp.getString(_kUsername);
    final password = sp.getString(_kPassword);
    if (url == null || username == null || password == null) return null;
    return WebDavCredential(
      url: url,
      remotePath: remotePath ?? 'mold-management.moldpkg',
      username: username,
      password: password,
    );
  }

  Future<void> saveCredential(WebDavCredential c) async {
    final sp = await _sp;
    await sp.setString(_kUrl, c.url.trim());
    await sp.setString(_kRemotePath, c.remotePath.trim());
    await sp.setString(_kUsername, c.username.trim());
    await sp.setString(_kPassword, c.password);
  }

  Future<void> clearCredential() async {
    final sp = await _sp;
    await sp.remove(_kUrl);
    await sp.remove(_kRemotePath);
    await sp.remove(_kUsername);
    await sp.remove(_kPassword);
  }

  Future<DateTime?> lastSyncAt() async {
    final sp = await _sp;
    final v = sp.getString(_kLastSync);
    return v == null ? null : DateTime.tryParse(v);
  }

  Future<String?> lastEtag() async {
    final sp = await _sp;
    return sp.getString(_kLastEtag);
  }

  Future<void> _saveState(SyncResult r) async {
    final sp = await _sp;
    await sp.setString(
        _kLastSync, r.syncedAt.toIso8601String());
    if (r.etag != null) await sp.setString(_kLastEtag, r.etag!);
  }

  /// 执行完整同步（下载 → 校验 → 落盘 → 重开数据库）。
  /// [onProgress] 回调阶段信息（1..5）。
  Future<SyncResult> syncNow(
    WebDavCredential credential, {
    void Function(String stage)? onProgress,
  }) async {
    final client = WebDavClient(credential);
    onProgress?.call('连接 WebDAV…');
    final (manifest, etag) = await client.fetchManifest();

    onProgress?.call('下载数据组件…');
    final configBytes = await client.downloadComponent(manifest.config);
    onProgress?.call('下载数据库…');
    final documentBytes = await client.downloadComponent(manifest.document);
    onProgress?.call('下载附件…');
    final attachmentsBytes =
        await client.downloadComponent(manifest.attachments);

    onProgress?.call('写入本地…');
    final appDir = await getApplicationDocumentsDirectory();
    final dataDir = Directory(p.join(appDir.path, 'sync-data'));
    if (!dataDir.existsSync()) dataDir.createSync(recursive: true);

    // 1) config
    File(p.join(dataDir.path, 'config.json'))
        .writeAsBytesSync(configBytes, flush: true);
    // 2) document db（先写临时文件，校验后再原子替换）
    final tmpDb = File(p.join(dataDir.path, 'mold-data.new.db'));
    tmpDb.writeAsBytesSync(documentBytes, flush: true);
    // 3) attachments zip 解压
    await _extractAttachments(attachmentsBytes, dataDir);

    // 替换数据库并重开（失败自动回退旧库由 replaceWith 的 .bak 兜底）
    await DbService.instance.replaceWith(tmpDb);
    if (tmpDb.existsSync()) tmpDb.deleteSync();

    final result = SyncResult(
        manifest: manifest, etag: etag, syncedAt: DateTime.now());
    await _saveState(result);
    return result;
  }

  Future<void> _extractAttachments(Uint8List zipBytes, Directory dataDir) async {
    final attDir = Directory(p.join(dataDir.path, 'attachments'));
    try {
      final archive = ZipDecoder().decodeBytes(zipBytes);
      if (archive.isEmpty) return;
      if (!attDir.existsSync()) attDir.createSync(recursive: true);
      for (final entry in archive) {
        if (entry.isFile) {
          // 仅解压 attachments/ 前缀条目 + index.json，跳过 manifest/workbook
          final name = entry.name;
          if (!name.startsWith('attachments/') && name != 'attachments/index.json') {
            continue;
          }
          final rel = name.startsWith('attachments/')
              ? name.substring('attachments/'.length)
              : 'index.json';
          if (rel.isEmpty) continue;
          final target = File(p.join(attDir.path, rel));
          target.parent.createSync(recursive: true);
          target.writeAsBytesSync(entry.content as List<int>, flush: true);
        }
      }
    } catch (e) {
      // 附件解压失败不阻断主流程（数据已落盘）
      // ignore: avoid_print
      print('附件解压失败（可忽略）: $e');
    }
  }
}
