/// 同步编排服务：从 Supabase 云端真源拉取数据到本地 SQLite。
/// 同步状态存 shared_preferences。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide SupabaseClient;

import '../data/db_service.dart';
import 'supabase_client.dart';
import 'supabase_config.dart';

class SyncService extends ChangeNotifier {
  SyncService._();
  static final SyncService instance = SyncService._();

  static const _kLegacyLastSync = 'last_sync_at';
  static const _kLastSyncPrefix = 'last_sync_at:';
  static const _kEmptyTableWatermark = '1970-01-01T00:00:00.000Z';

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
    DateTime? latest;
    final values = <String?>[
      sp.getString(_kLegacyLastSync),
      ...kTableEn.keys.map((name) => sp.getString(_watermarkKey(name))),
    ];
    for (final value in values) {
      final parsed = value == null ? null : DateTime.tryParse(value);
      if (parsed != null && (latest == null || parsed.isAfter(latest))) {
        latest = parsed;
      }
    }
    return latest;
  }

  static String _watermarkKey(String sheetName) =>
      '$_kLastSyncPrefix${kTableEn[sheetName] ?? sheetName}';

  static String? _maxUpdatedAt(List<Map<String, String>> rows) {
    String? latest;
    for (final row in rows) {
      final value = row['updated_at'];
      if (value != null &&
          value.isNotEmpty &&
          (latest == null || value.compareTo(latest) > 0)) {
        latest = value;
      }
    }
    return latest;
  }

  static bool _isClockSkewError(Object error) {
    final message = '$error';
    return message.contains('PGRST303') ||
        message.contains('JWT issued at future');
  }

  /// 是否属于「可重试」的瞬时错误：网络超时/断开、5xx、限流等。
  /// 鉴权类（4xx 的 PGRST/401/403）和业务类错误不重试，直接抛出定位。
  static bool _isRetryableError(Object error) {
    final message = '$error';
    if (message.contains('SocketException')) return true;
    if (message.contains('TimeoutException')) return true;
    if (message.contains('ClientException')) return true;
    if (message.contains('HttpException')) return true;
    if (message.contains('handshake')) return true;
    if (message.contains('500') ||
        message.contains('502') ||
        message.contains('503') ||
        message.contains('504')) {
      return true;
    }
    // PGRST301 连接池耗尽 / 网络瞬时失败
    if (message.contains('PGRST301')) return true;
    return false;
  }

  /// 单表拉取，带瞬时错误自动重试（网络抖动/超时/5xx），退避 1s/3s/7s。
  /// 分页拉取某表全量云端 id（删除对账用）。
  Future<List<String>> _pullAllIds(String tableEn) async {
    const page = 1000;
    const hardLimit = 200000;
    final ids = <String>[];
    for (var offset = 0; offset < hardLimit; offset += page) {
      final data = await Supabase.instance.client
          .from(tableEn)
          .select('id')
          .order('id')
          .range(offset, offset + page - 1);
      for (final item in data) {
        final id = item['id'];
        if (id != null) ids.add(id.toString());
      }
      if (data.length < page) break;
    }
    return ids;
  }

  Future<List<Map<String, String>>> _pullTableWithRetry(
    SupabaseClient client,
    String sheetName, {
    String? since,
  }) async {
    var delay = const Duration(seconds: 1);
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        return await client.pullTable(sheetName, since: since);
      } catch (error) {
        // 时钟偏差：等 3 秒后重试一次（JWT future 一般等系统时间对上即可）。
        if (_isClockSkewError(error) && attempt == 0) {
          await Future<void>.delayed(const Duration(seconds: 3));
          continue;
        }
        if (!_isRetryableError(error)) rethrow;
        if (attempt >= 3) rethrow; // 重试耗尽，抛出给上层处理
        await Future<void>.delayed(delay);
        delay = Duration(seconds: delay.inSeconds * 2 + 1);
      }
    }
    throw StateError('unreachable: pullTable retry exhausted');
  }

  static const _kSupabaseUrl = 'supabase_url';
  /// 旧版明文 Key 在 shared_preferences 里的键（迁移后应删除）。
  static const _kSupabaseKeyLegacy = 'supabase_key';
  static const _kSupabaseKeySecure = 'supabase_secret_key';

  /// 敏感凭据使用平台安全存储（Android Keystore / iOS Keychain / Web localStorage），
  /// 不再以明文写入 shared_preferences（P0-4 加固）。
  static const FlutterSecureStorage _secure = FlutterSecureStorage();

  /// 读取已保存的 Supabase 凭据；无则返回 null。
  /// 兼容迁移：旧版明文 shared_preferences(_kSupabaseKeyLegacy) 自动迁移到
  /// 安全存储并清除明文；即使安全存储已持有值，也会清掉残留的旧版明文键
  /// （覆盖「上次迁移只做了一半」的场景）。
  Future<SupabaseCredential?> loadSupabaseCredential() async {
    final sp = await _sp;
    final url = sp.getString(_kSupabaseUrl);
    var key = await _secure.read(key: _kSupabaseKeySecure);
    if (key == null || key.isEmpty) {
      final legacy = sp.getString(_kSupabaseKeyLegacy);
      if (legacy != null && legacy.isNotEmpty) {
        key = legacy;
        await _secure.write(key: _kSupabaseKeySecure, value: key);
      }
    }
    // 部分迁移兜底：只要安全存储确认持有值（或刚迁入），就删除旧版明文残留。
    if (sp.containsKey(_kSupabaseKeyLegacy)) {
      await sp.remove(_kSupabaseKeyLegacy);
    }
    if (url == null || key == null || key.isEmpty) return null;
    return SupabaseCredential(url: url, secretKey: key);
  }

  Future<void> saveSupabaseCredential(SupabaseCredential c) async {
    final sp = await _sp;
    await sp.setString(_kSupabaseUrl, c.url.trim());
    await _secure.write(key: _kSupabaseKeySecure, value: c.secretKey.trim());
  }

  Future<void> clearSupabaseCredential() async {
    final sp = await _sp;
    await sp.remove(_kSupabaseUrl);
    await _secure.delete(key: _kSupabaseKeySecure);
  }

  /// 从 Supabase 云端真源同步业务表到本地 SQLite。
  /// 云端为真源，本地为副本。默认使用内置配置（内部员工 App）。
  /// [credential] 可传入自定义凭据；[onProgress] 回调阶段信息。
  /// [force] 为 true 时忽略增量水位，清空本地增量标记并整表全量重新拉取，
  ///   用于怀疑本地数据与云端不一致、需要「强制刷新」的场景。
  ///
  /// 同步策略（增量优先）：
  /// - 无水位（首次）→ 全量拉取 + 整表替换（保留历史兼容）
  /// - 有水位 → 每张表按各自的 `updated_at > 水位` 拉取并 upsert
  /// - 旧版全局水位仅作为升级后的首次增量起点，成功后迁移为逐表水位
  /// 删除无法由增量查询感知，仍由手动强制全量同步清理。
  Future<SupabasePullResult> syncFromSupabase({
    SupabaseCredential? credential,
    void Function(String stage)? onProgress,
    bool force = false,
  }) async {
    final cred = credential ?? builtInSupabaseCredential;
    final progress = onProgress;
    // 整体重试：瞬时网络错误（抖动/超时/5xx）自动整轮重试，最多 3 次。
    // 避免「某张表偶发拉取失败 → 整次同步失败 → 水位不推进 → 每次都要手动重试」。
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        return await _doSync(cred, progress, force);
      } catch (e) {
        lastError = e;
        // 仅瞬时错误重试；鉴权/业务错误直接抛出。
        if (!_isRetryableError(e) && !_isClockSkewError(e)) rethrow;
        if (attempt < 2) {
          await Future<void>.delayed(Duration(seconds: 2 + attempt * 3));
        }
      }
    }
    throw lastError ?? StateError('sync failed');
  }

  Future<SupabasePullResult> _doSync(
    SupabaseCredential cred,
    void Function(String stage)? progress,
    bool force,
  ) async {
    progress?.call('连接 Supabase…');
    final client = SupabaseClient(cred);

    final sp = await _sp;
    final sheetNames = kTableEn.keys.toList();
    // 强制刷新：清空增量水位，退化为首次全量拉取 + 整表替换。
    if (force) {
      await sp.remove(_kLegacyLastSync);
      for (final name in sheetNames) {
        await sp.remove(_watermarkKey(name));
      }
    }
    final legacyWatermark = sp.getString(_kLegacyLastSync);
    final watermarks = <String, String?>{
      for (final name in sheetNames)
        name: sp.getString(_watermarkKey(name)) ?? legacyWatermark,
    };
    final incremental =
        watermarks.values.every((value) => value != null && value.isNotEmpty);

    // 确保本地库已打开（io 端自动创建缺失的数据库文件；Web 端直接打开 IndexedDB）。
    if (!DbService.instance.isOpen) {
      await DbService.instance.openForSync();
    }
    // 同步/替换前备份当前本地库（双保险，云端数据被误操作/损坏时可恢复）。
    await DbService.instance.backupLocalDb(keep: 10);

    progress?.call(
        force ? '清空本地并全量拉取云端…' : (incremental ? '增量拉取云端变更…' : '拉取云端数据…'));
    var total = 0;
    final counts = <String, int>{};
    final nextWatermarks = <String, String>{
      if (incremental)
        for (final name in sheetNames) name: watermarks[name]!,
    };

    if (!incremental) {
      // 首次：全量拉取 + 整表替换。
      final dataByCn = <String, List<Map<String, String>>>{};
      for (final name in sheetNames) {
        final rows = await _pullTableWithRetry(client, name);
        dataByCn[name] = rows;
        counts[name] = rows.length;
        total += rows.length;
        nextWatermarks[name] = _maxUpdatedAt(rows) ?? _kEmptyTableWatermark;
      }
      await DbService.instance.importSupabaseData(dataByCn);
    } else {
      // 增量：每张表只使用自己的水位，避免同步期间其他表的较新时间戳
      // 越过本表尚未拉取的更新。
      for (final name in sheetNames) {
        final watermark = watermarks[name]!;
        final rows = await _pullTableWithRetry(
          client,
          name,
          since: watermark,
        );
        counts[name] = rows.length;
        total += rows.length;
        if (rows.isNotEmpty) {
          await DbService.instance.upsertRows(name, rows);
          final latest = _maxUpdatedAt(rows);
          if (latest != null && latest.compareTo(watermark) > 0) {
            nextWatermarks[name] = latest;
          }
        }
        // 删除对账（P1：此前增量从不传播删除，云端已删的行在本地永久保留）：
        // 分页拉全量云端 id，本地多出的行删除。失败不阻断同步（下轮再试）。
        final tableEn = kTableEn[name];
        if (tableEn != null) {
          try {
            final cloudIds = await _pullAllIds(tableEn);
            await DbService.instance.pruneAbsentIds(name, cloudIds.toSet());
          } catch (e) {
            // 对账失败仅记录，不影响主同步
            if (kDebugMode) {
              print('「$name」删除对账失败（下轮重试）: $e');
            }
          }
        }
      }
    }

    // 所有本地写入成功后再推进水位；失败时下次会重复拉取，upsert 保证幂等。
    for (final entry in nextWatermarks.entries) {
      await sp.setString(_watermarkKey(entry.key), entry.value);
    }
    await sp.remove(_kLegacyLastSync);

    // 通知各页面数据已更新，自动刷新内容。
    dataVersion++;
    notifyListeners();

    progress?.call('完成');
    return SupabasePullResult(total: total, tableCounts: counts);
  }
}
