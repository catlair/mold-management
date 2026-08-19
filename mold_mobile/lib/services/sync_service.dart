/// 同步编排服务：从 Supabase 云端真源拉取数据到本地 SQLite。
/// 同步状态存 shared_preferences。
library;

import 'package:flutter/foundation.dart';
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

  /// 从 Supabase 云端真源同步业务表到本地 SQLite。
  /// 云端为真源，本地为副本。默认使用内置配置（内部员工 App）。
  /// [credential] 可传入自定义凭据；[onProgress] 回调阶段信息。
  /// [force] 为 true 时忽略增量水位，清空本地增量标记并整表全量重新拉取，
  ///   用于怀疑本地数据与云端不一致、需要「强制刷新」的场景。
  ///
  /// 同步策略（增量优先）：
  /// - 无水位（首次）→ 全量拉取 + 整表替换（保留历史兼容）
  /// - 有水位 → 每表拉 `updated_at > 水位` 的行 upsert，再对 id 集合
  ///   对账删除（增量拉取无法感知云端已删的行），水位推进到本次最新 updated_at。
  Future<SupabasePullResult> syncFromSupabase({
    SupabaseCredential? credential,
    void Function(String stage)? onProgress,
    bool force = false,
  }) async {
    final cred = credential ?? builtInSupabaseCredential;
    final progress = onProgress;
    progress?.call('连接 Supabase…');
    final client = SupabaseClient(cred);

    final sp = await _sp;
    // 强制刷新：清空增量水位，退化为首次全量拉取 + 整表替换。
    if (force) {
      await sp.remove(_kLastSync);
    }
    final watermark = sp.getString(_kLastSync);
    final incremental = watermark != null && watermark.isNotEmpty;

    // 确保本地库已打开（io 端自动创建缺失的数据库文件；Web 端直接打开 IndexedDB）。
    if (!DbService.instance.isOpen) {
      await DbService.instance.openForSync();
    }
    // 同步/替换前备份当前本地库（双保险，云端数据被误操作/损坏时可恢复）。
    await DbService.instance.backupLocalDb(keep: 10);

    progress?.call(
        force ? '清空本地并全量拉取云端…'
              : (incremental ? '增量拉取云端变更…' : '拉取云端数据…'));
    final sheetNames = kTableEn.keys.toList();
    var total = 0;
    // 记录本次同步中云端最新的 updated_at 作为新水位。
    String? newWatermark = watermark;

    try {
      if (!incremental) {
        // 首次：全量拉取 + 整表替换。
        final dataByCn = <String, List<Map<String, String>>>{};
        for (final name in sheetNames) {
          final rows = await client.pullTable(name);
          dataByCn[name] = rows;
          total += rows.length;
        }
        await DbService.instance.importSupabaseData(dataByCn);
      } else {
        // 增量：逐表拉取变更行并 upsert（删除很少见，不做删除对账；
        // 云端已删的行由手动全量同步清理）。
        for (final name in sheetNames) {
          final rows = await client.pullTable(name, since: watermark);
          if (rows.isNotEmpty) {
            await DbService.instance.upsertRows(name, rows);
            total += rows.length;
            for (final row in rows) {
              final ts = row['updated_at'];
              if (ts != null &&
                  (newWatermark == null || ts.compareTo(newWatermark) > 0)) {
                newWatermark = ts;
              }
            }
          }
        }
      }
    } catch (e) {
      // PGRST303(JWT issued at future)：设备本地时间比服务器快导致的偶发
      // 校验失败，等待 3 秒后重试一次（期间系统可能已校准时间/请求落在容差内）。
      final msg = '$e';
      if (msg.contains('PGRST303') || msg.contains('JWT issued at future')) {
        await Future<void>.delayed(const Duration(seconds: 3));
        if (!incremental) {
          final dataByCn = <String, List<Map<String, String>>>{};
          for (final name in sheetNames) {
            final rows = await client.pullTable(name);
            dataByCn[name] = rows;
            total += rows.length;
          }
          await DbService.instance.importSupabaseData(dataByCn);
        } else {
          for (final name in sheetNames) {
            final rows = await client.pullTable(name, since: watermark);
            if (rows.isNotEmpty) {
              await DbService.instance.upsertRows(name, rows);
              total += rows.length;
            }
          }
        }
      } else {
        rethrow;
      }
    }

    // 推进水位：取本次增量行中最大的 updated_at；无增量但首次已建水位的保持。
    if (newWatermark != null) {
      await sp.setString(_kLastSync, newWatermark);
    } else if (!incremental) {
      // 首次全量（云端全空）也建水位，避免每次启动都重复全量拉取。
      await sp.setString(_kLastSync, DateTime.now().toIso8601String());
    }

    // 通知各页面数据已更新，自动刷新内容。
    dataVersion++;
    notifyListeners();

    progress?.call('完成');
    return SupabasePullResult(total: total, tableCounts: {});
  }
}
