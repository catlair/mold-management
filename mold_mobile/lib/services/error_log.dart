/// 简易错误日志：所有异常追加写入应用文档目录 error.log，
/// 便于手机上排查（错误弹窗文本无法复制时，日志可读）。
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class ErrorLog {
  ErrorLog._();
  static final ErrorLog instance = ErrorLog._();

  String? _path;

  Future<String> _logPath() async {
    if (_path != null) return _path!;
    final dir = await getApplicationDocumentsDirectory();
    _path = p.join(dir.path, 'error.log');
    return _path!;
  }

  /// 追加一条错误日志（线程安全：文件追加写入）。
  Future<void> write(String tag, Object error, [StackTrace? stack]) async {
    try {
      final file = File(await _logPath());
      final line = '${DateTime.now().toIso8601String()} [$tag] $error'
          '${stack == null ? '' : '\n$stack'}\n';
      final raf = await file.open(mode: FileMode.append);
      await raf.writeString(line);
      await raf.close();
    } catch (_) {
      // 日志写入失败不影响主流程
    }
  }

  /// 读取日志全文（设置页可展示/复制）。
  Future<String> readAll() async {
    try {
      final file = File(await _logPath());
      if (!file.existsSync()) return '（暂无错误日志）';
      return file.readAsStringSync();
    } catch (e) {
      return '读取日志失败：$e';
    }
  }
}
