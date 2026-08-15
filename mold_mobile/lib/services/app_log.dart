/// 应用错误日志收集：捕获 Flutter 框架/异步异常，写入本地文件，
/// 供设置页查看与复制，便于远程定位（如「新建会话黑屏」类问题）。
library;

import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class AppLog {
  AppLog._();
  static final AppLog instance = AppLog._();

  File? _file;
  static const int _maxLines = 800;

  /// 在 main() 中调用，安装全局错误捕获。
  static void install() {
    FlutterError.onError = (details) {
      instance._write('[FlutterError] ${details.exception}');
      if (details.stack != null) instance._write(details.stack.toString());
      FlutterError.dumpErrorToConsole(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      instance._write('[Platform] $error');
      instance._write(stack.toString());
      return true;
    };
  }

  /// 手动追加一条日志（业务关键路径）。
  static void log(String message) => instance._write('[log] $message');

  Future<File> _ensureFile() async {
    if (_file != null) return _file!;
    final dir = await getApplicationDocumentsDirectory();
    _file = File(p.join(dir.path, 'app_errors.log'));
    return _file!;
  }

  void _write(String text) {
    // 追加写文件，主流程不等待（日志失败不影响功能）。
    unawaited(_appendAsync(text));
  }

  Future<void> _appendAsync(String text) async {
    try {
      final f = await _ensureFile();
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
    } catch (_) {
      // 日志写入失败不影响主流程
    }
  }

  /// 读取日志全文（供设置页展示/复制）。
  Future<String> readAll() async {
    try {
      final f = await _ensureFile();
      if (!await f.exists()) return '（暂无错误日志）';
      return await f.readAsString();
    } catch (_) {
      return '（读取日志失败）';
    }
  }

  /// 清空日志。
  Future<void> clear() async {
    try {
      final f = await _ensureFile();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
