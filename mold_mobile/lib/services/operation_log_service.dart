/// 操作日志服务（移动端：PWA/APK）。
///
/// 统一把业务增删改操作写入云端 Supabase `operation_log` 表（与桌面端共用，
/// 单一数据源，PC 端可统一查看）。
///
/// 记录「谁、从哪个平台、哪台设备」触发：
///   - 已登录的 PWA 端：user = 登录账号（邮箱前缀），platform = Web(PWA)
///   - 未登录的 PWA 端 / APK 端：user = 匿名用户（平台区分来源）
///   - device：持久化 uuid（per-device），用于区分同平台不同设备
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/supabase_client.dart';
import 'auth_service.dart';
import 'supabase_config.dart';

class OperationLogService {
  OperationLogService._();
  static final OperationLogService instance = OperationLogService._();

  SupabaseClient? _client;
  SupabaseClient get _supabase => _client ??= builtInSupabaseClient();

  static const String _deviceKey = 'operation-log-device-id';

  /// 当前操作人：已登录端为账号，无登录端为匿名用户。
  String get _currentUser {
    if (!kIsWeb) return '匿名用户';
    if (AuthService.instance.isLoggedIn) {
      final label = AuthService.instance.currentUserLabel;
      if (label.isNotEmpty && label != '未登录' && label != '未初始化') {
        return label;
      }
    }
    return '匿名用户';
  }

  /// 平台来源。
  String get _platform {
    if (kIsWeb) return 'Web(PWA)';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'Android';
      case TargetPlatform.iOS:
        return 'iOS';
      case TargetPlatform.windows:
        return '桌面';
      default:
        return '移动端';
    }
  }

  /// 读取（不存在则生成）持久化设备 ID（per-device，区分同平台不同设备）。
  Future<String> deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_deviceKey);
    if (id == null || id.isEmpty) {
      id = '${_platform.toLowerCase().replaceAll('(', '').replaceAll(')', '')}-'
          '${DateTime.now().millisecondsSinceEpoch.toRadixString(16)}'
          '${_randSuffix()}';
      await prefs.setString(_deviceKey, id);
    }
    return id;
  }

  String _randSuffix() {
    // 简易随机后缀，避免并发/同毫秒冲突（非加密用途）。
    return (DateTime.now().microsecondsSinceEpoch & 0xffffff).toRadixString(16);
  }

  /// 记录一条操作日志（尽力而为：失败仅日志，不阻塞业务写入）。
  Future<void> log(
    String tableName,
    String operation,
    String recordId,
    String summary,
  ) async {
    try {
      final device = await deviceId();
      final row = <String, dynamic>{
        'tableName': tableName,
        'operation': operation,
        'recordId': recordId,
        'summary': summary,
        'user': _currentUser,
        'platform': _platform,
        'device': device,
        // ts 用云端默认（now()），不传让数据库生成 Unix 秒，避免与本地时间偏差。
      };
      await _supabase.upsertOperationLog(row);
    } catch (e) {
      // 日志失败不影响主流程；仅在调试环境打印。
      // ignore: avoid_print
      debugPrint('操作日志写入失败: $e');
    }
  }
}
