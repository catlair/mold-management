/// 日志存储（Web 平台）：写入 shared_preferences（localStorage）。
/// 与 io 端接口完全一致；容量上限 200 条（localStorage 体积有限）。
library;

import 'package:shared_preferences/shared_preferences.dart';

class LogStore {
  LogStore._();
  static final LogStore instance = LogStore._();

  static const int _maxLines = 200;
  static String _key(String ns) => 'app_log_$ns';

  /// 追加一条日志（失败静默，不影响主流程）。
  Future<void> write(String namespace, String text) async {
    try {
      final sp = await SharedPreferences.getInstance();
      final line = '${DateTime.now().toIso8601String()} $text';
      final list = sp.getStringList(_key(namespace)) ?? [];
      list.add(line);
      if (list.length > _maxLines) {
        list.removeRange(0, list.length - _maxLines);
      }
      await sp.setStringList(_key(namespace), list);
    } catch (_) {}
  }

  /// 读取日志全文（供设置页展示/复制）。
  Future<String> readAll(String namespace) async {
    try {
      final sp = await SharedPreferences.getInstance();
      final list = sp.getStringList(_key(namespace)) ?? [];
      if (list.isEmpty) return '（暂无错误日志）';
      return list.join('\n');
    } catch (_) {
      return '（读取日志失败）';
    }
  }

  /// 清空日志。
  Future<void> clear(String namespace) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.remove(_key(namespace));
    } catch (_) {}
  }
}
