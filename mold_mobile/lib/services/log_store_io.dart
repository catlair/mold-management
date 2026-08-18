/// 日志存储（io 平台）：追加写入应用文档目录文件。
///   - namespace 'app'   → app_errors.log（AppLog 使用，上限 800 行）
///   - namespace 'error' → error.log（ErrorLog 使用）
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class LogStore {
  LogStore._();
  static final LogStore instance = LogStore._();

  final Map<String, File?> _files = {};
  static const int _maxLines = 800;

  Future<File> _fileFor(String namespace) async {
    final existing = _files[namespace];
    if (existing != null) return existing;
    final dir = await getApplicationDocumentsDirectory();
    final name = namespace == 'error' ? 'error.log' : 'app_errors.log';
    final f = File(p.join(dir.path, name));
    _files[namespace] = f;
    return f;
  }

  /// 追加一条日志（失败静默，不影响主流程）。
  Future<void> write(String namespace, String text) async {
    try {
      final f = await _fileFor(namespace);
      final line = '${DateTime.now().toIso8601String()} $text';
      if (await f.exists()) {
        final existing = await f.readAsString();
        final lines = existing.split('\n');
        if (lines.length >= _maxLines) {
          final keep = lines.sublist(lines.length - _maxLines + 1);
          await f.writeAsString('${keep.join('\n')}\n$line\n', flush: true);
        } else {
          await f.writeAsString('$existing\n$line\n', flush: true);
        }
      } else {
        await f.writeAsString('$line\n', flush: true);
      }
    } catch (_) {}
  }

  /// 读取日志全文（供设置页展示/复制）。
  Future<String> readAll(String namespace) async {
    try {
      final f = await _fileFor(namespace);
      if (!await f.exists()) return '（暂无错误日志）';
      return await f.readAsString();
    } catch (_) {
      return '（读取日志失败）';
    }
  }

  /// 清空日志。
  Future<void> clear(String namespace) async {
    try {
      final f = await _fileFor(namespace);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
