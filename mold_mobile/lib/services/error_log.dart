/// 简易错误日志：所有异常追加写入日志存储
/// （io 平台写文件，Web 平台写 localStorage），便于排查问题。
library;

import 'log_store.dart';

class ErrorLog {
  ErrorLog._();
  static final ErrorLog instance = ErrorLog._();

  static const String _ns = 'error';

  /// 追加一条错误日志。
  Future<void> write(String tag, Object error, [StackTrace? stack]) async {
    final line = '${DateTime.now().toIso8601String()} [$tag] $error'
        '${stack == null ? '' : '\n$stack'}';
    await LogStore.instance.write(_ns, line);
  }

  /// 读取日志全文（设置页可展示/复制）。
  Future<String> readAll() => LogStore.instance.readAll(_ns);
}
