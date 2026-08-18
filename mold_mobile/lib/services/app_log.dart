/// 应用错误日志收集：捕获 Flutter 框架/异步异常，写入日志存储
/// （io 平台写文件，Web 平台写 localStorage），供设置页查看与复制。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'log_store.dart';

class AppLog {
  AppLog._();
  static final AppLog instance = AppLog._();

  static const String _ns = 'app';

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

  void _write(String text) {
    // 追加写存储，主流程不等待（日志失败不影响功能）。
    unawaited(LogStore.instance.write(_ns, text));
  }

  /// 读取日志全文（供设置页展示/复制）。
  Future<String> readAll() => LogStore.instance.readAll(_ns);

  /// 清空日志。
  Future<void> clear() => LogStore.instance.clear(_ns);
}
