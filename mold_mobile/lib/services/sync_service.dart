/// 同步编排服务：从 Supabase 云端真源拉取数据到本地 SQLite。
/// 同步状态存 shared_preferences。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/db_service.dart';
import 'supabase_client.dart';
import 'supabase_config.dart';

class SyncService extends ChangeNotifier {
  SyncService._();
  static final SyncService instance = SyncService._();

  static const _kLastSync = 'last_sync_at';

  /// 数据版本号：每次从云端成功同步后自增，供各页面监听并刷新数据。
  int dataVersion = 0;

  /// 本地录入后调用：自增版本号并通知各页面刷新数据。
  void bumpVersion() {
    dataVersion++;
    notifyListeners();
  }

  Future<SharedPreferences> get _sp => SharedPreferences.getInstance();

  Future<DateTime?> lastSyncAt() async {
    final sp = await _sp;
    final v = sp.getString(_kLastSync);
    return v == null ? null : DateTime.tryParse(v);
  }

  static const _kSupabaseUrl = 'supabase_url';
  static const _kSupabaseKey = 'supabase_key';

  /// 读取已保存的 Supabase 凭据；无则返回 null。
  Future<SupabaseCredential?> loadSupabaseCredential() async {
    final sp = await _sp;
    final url = sp.getString(_kSupabaseUrl);
    final key = sp.getString(_kSupabaseKey);
    if (url == null || key == null) return null;
    return SupabaseCredential(url: url, secretKey: key);
  }

  Future<void> saveSupabaseCredential(SupabaseCredential c) async {
    final sp = await _sp;
    await sp.setString(_kSupabaseUrl, c.url.trim());
    await sp.setString(_kSupabaseKey, c.secretKey.trim());
  }

  Future<void> clearSupabaseCredential() async {
    final sp = await _sp;
    await sp.remove(_kSupabaseUrl);
    await sp.remove(_kSupabaseKey);
  }

  /// 从 Supabase 云端真源拉取全部业务表并整表替换本地 SQLite。
  /// 云端为真源，本地为副本。默认使用内置配置（内部员工 App）。
  /// [credential] 可传入自定义凭据；[onProgress] 回调阶段信息。
  Future<SupabasePullResult> syncFromSupabase({
    SupabaseCredential? credential,
    void Function(String stage)? onProgress,
  }) async {
    final cred = credential ?? builtInSupabaseCredential;
    final progress = onProgress;
    progress?.call('连接 Supabase…');
    final client = SupabaseClient(cred);

    progress?.call('拉取云端数据…');
    final sheetNames = kTableEn.keys.toList();
    // 一次性拉取并组装 中文表名 -> 行数据
    final dataByCn = <String, List<Map<String, String>>>{};
    var total = 0;
    try {
      for (final name in sheetNames) {
        final rows = await client.pullTable(name);
        dataByCn[name] = rows;
        total += rows.length;
      }
    } catch (e) {
      // PGRST303(JWT issued at future)：设备本地时间比服务器快导致的偶发
      // 校验失败，等待 3 秒后重试一次（期间系统可能已校准时间/请求落在容差内）。
      final msg = '$e';
      if (msg.contains('PGRST303') || msg.contains('JWT issued at future')) {
        await Future<void>.delayed(const Duration(seconds: 3));
        for (final name in sheetNames) {
          if (dataByCn.containsKey(name)) continue;
          final rows = await client.pullTable(name);
          dataByCn[name] = rows;
          total += rows.length;
        }
      } else {
        rethrow;
      }
    }

    progress?.call('备份本地数据…');

    // 统一使用与 main() 一致的默认数据库路径（appDir/mold-data.db），
    // 避免与启动时打开的库路径不一致导致「二次打开无内容」。
    if (!DbService.instance.isOpen) {
      final opened = await DbService.instance.open();
      if (!opened) {
        // 首次无本地库：先建空库以便写入
        final appDir = await getApplicationDocumentsDirectory();
        final dbFile = File(p.join(appDir.path, 'mold-data.db'));
        dbFile.createSync(recursive: true);
        await DbService.instance.open(path: dbFile.path);
      }
    }

    // 双保险：整表替换前先备份当前本地库（云端数据被误操作/损坏时可恢复）。
    await DbService.instance.backupLocalDb(keep: 10);

    await DbService.instance.importSupabaseData(dataByCn);

    final sp = await _sp;
    await sp.setString(_kLastSync, DateTime.now().toIso8601String());

    // 通知各页面数据已更新，自动刷新内容。
    dataVersion++;
    notifyListeners();

    progress?.call('完成');
    return SupabasePullResult(total: total, tableCounts: {});
  }
}
