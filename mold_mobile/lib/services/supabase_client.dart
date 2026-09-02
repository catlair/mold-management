/// Supabase（官方 supabase_flutter SDK）客户端：从云端真源拉取业务数据。
///
/// 移动端通过官方 SDK + key 读取云端（与桌面端双写同一真源），
/// 拉取结果写入本地 SQLite 供只读浏览；本地保留副本（云端不可用时可离线查看）。
///
/// 全平台（APK/PWA）统一：anon key 初始化 + 员工账号登录（登录后带 JWT，受 RLS 约束）。
library;

import 'package:supabase_flutter/supabase_flutter.dart' hide SupabaseClient;

import 'connectivity_service.dart';

/// 中文表名 -> 英文表名（与桌面端 supabase.rs / supabase/schema.sql 一致）。
const Map<String, String> kTableEn = {
  '螺丝规格表': 'screw_spec',
  '冲头信息表': 'punch_info',
  '冲头入库记录': 'punch_in',
  '冲头领用记录': 'punch_out',
  '冲头-螺丝规格关联': 'punch_screw_rel',
  '冲头库存汇总': 'punch_stock',
  '牙板信息表': 'die_info',
  '牙板入库记录': 'die_in',
  '牙板领用记录': 'die_out',
  '牙板-螺丝规格关联': 'die_screw_rel',
  '牙板库存汇总': 'die_stock',
  '皮带信息表': 'belt_info',
  '皮带入库记录': 'belt_in',
  '皮带使用记录': 'belt_usage',
  '皮带库存汇总': 'belt_stock',
  '主模具信息表': 'main_mold_info',
  '主模具入库记录': 'main_mold_in',
  '主模具使用记录': 'main_mold_usage',
  '主模具-线材关联': 'main_mold_wire_rel',
  '主模具库存汇总': 'main_mold_stock',
  '剪刀信息表': 'scissor_info',
  '剪刀入库记录': 'scissor_in',
  '剪刀使用记录': 'scissor_usage',
  '剪刀-线材关联': 'scissor_wire_rel',
  '剪刀库存汇总': 'scissor_stock',
  '上冲信息表': 'upper_punch_info',
  '上冲入库记录': 'upper_punch_in',
  '上冲使用记录': 'upper_punch_usage',
  '上冲-线材关联': 'upper_punch_wire_rel',
  '上冲库存汇总': 'upper_punch_stock',
};

/// Supabase 凭据。
class SupabaseCredential {
  final String url;
  final String secretKey;
  const SupabaseCredential({required this.url, required this.secretKey});
}

/// Supabase 拉取结果。
class SupabasePullResult {
  final int total;
  final Map<String, int> tableCounts;
  const SupabasePullResult({required this.total, required this.tableCounts});
}

/// 基于官方 supabase_flutter SDK 的客户端。
class SupabaseClient {
  final SupabaseCredential credential;

  SupabaseClient(this.credential);

  String get _url => credential.url.trim().replaceAll(RegExp(r'/+$'), '');

  /// 全平台（APK/PWA）统一用 anon/publishable key 初始化 + 员工账号登录
  /// （supabase_flutter 的 Supabase.initialize 拒绝 secret key）。
  String get _key => const String.fromEnvironment('SUPABASE_ANON_KEY').trim();

  /// 初始化官方 SDK（全局单例，已初始化则复用）。
  Future<void> ensureInitialized() async {
    if (!Supabase.instance.isInitialized) {
      await Supabase.initialize(
        url: _url,
        publishableKey: _key,
      );
    }
  }

  Future<void> _ensure() => ensureInitialized();

  /// 拉取单张表数据（camelCase 列名）。
  /// [since] 非空时增量拉取：只取 updated_at 大于等于 since 的行（gte：与水位同时间戳的行
  /// 会重复拉取、由本地 upsert 幂等吸收，保证同秒批量写入不漏）。
  /// 分页拉取（每页 1000 行，带稳定排序）：单请求默认截断 1000 行，
  /// 截断结果整表写入/推进水位会永久漏数据。
  Future<List<Map<String, String>>> pullTable(
      String sheetName, {String? since}) async {
    final tableEn = kTableEn[sheetName];
    if (tableEn == null) return const [];
    await _ensure();
    const page = 1000;
    // 安全上限：防异常服务端翻页不收敛
    const hardLimit = 200000;
    final incremental = since != null && since.isNotEmpty;
    final out = <Map<String, String>>[];
    for (var offset = 0; offset < hardLimit; offset += page) {
      // 分页链：过滤/排序必须在 range 之前（稳定排序保证翻页不丢行/不重行）
      final data = incremental
          ? await Supabase.instance.client.from(tableEn).select().gte(
              'updated_at', since!).order('updated_at').order('id').range(
              offset, offset + page - 1)
          : await Supabase.instance.client.from(tableEn).select().order('id').range(
              offset, offset + page - 1);
      for (final item in data) {
        final row = <String, String>{};
        item.forEach((k, v) {
          row[k] = v == null ? '' : v.toString();
        });
        out.add(row);
      }
      if (data.length < page) break;
    }
    return out;
  }

  /// 拉取全部业务表。
  Future<SupabasePullResult> pullAll(List<String> sheetNames) async {
    var total = 0;
    final counts = <String, int>{};
    for (final name in sheetNames) {
      final rows = await pullTable(name);
      counts[name] = rows.length;
      total += rows.length;
    }
    return SupabasePullResult(total: total, tableCounts: counts);
  }

  /// 测试连接：读取螺丝规格表条数。
  Future<int> testConnection() async {
    await _ensure();
    final data = await Supabase.instance.client.from('screw_spec').select('id');
    return (data as List).length;
  }

  /// 判断指定中文表名是否存在对应英文表。
  bool hasTable(String sheetName) => kTableEn.containsKey(sheetName);

  /// 生成并分配下一个全局唯一 ID（调用云端 next_id RPC，跨端唯一）。
  /// [seqName] 业务序列名（如 'die'）；[prefix] ID 前缀（如 'YB'）。
  /// 云端不可用或 RPC 失败时返回 null，调用方可改用本地序号兜底。
  Future<String?> nextId(String seqName, String prefix) async {
    try {
      await _ensure();
      final res = await Supabase.instance.client
          .rpc('next_id', params: {'p_seq': seqName, 'p_prefix': prefix});
      if (res == null || res is! String || res.isEmpty) return null;
      return res;
    } catch (_) {
      return null;
    }
  }

  /// upsert 单行到指定英文表（按主键 id 合并，last-write-wins）。
  /// [insert] 为 true 时（新增场景）使用纯 INSERT：云端主键冲突会抛错而非覆盖，
  /// 避免同 id 覆盖已有数据；false 时（编辑/库存重算）按主键合并覆盖。
  /// [updatedAt] 为 true 时附上 updated_at。
  ///
  /// 离线守卫（B1 只读缓存）：离线时禁止云端写入，抛 OfflineException，
  /// 各 UI 写入口捕获后提示「当前离线，仅可浏览」，避免误操作。
  Future<void> upsertRow(
    String sheetName,
    Map<String, String> row, {
    bool updatedAt = true,
    bool insert = false,
  }) async {
    _guardOnline();
    final tableEn = kTableEn[sheetName];
    if (tableEn == null) throw StateError('未配置表映射: $sheetName');
    await _ensure();
    final payload = <String, dynamic>{...row};
    if (updatedAt) {
      payload['updated_at'] = DateTime.now().toUtc().toIso8601String();
    }
    if (insert) {
      await Supabase.instance.client.from(tableEn).insert(payload);
    } else {
      await Supabase.instance.client.from(tableEn).upsert(payload);
    }
  }

  /// 删除指定英文表中 id 匹配的记录。
  Future<void> deleteRow(String sheetName, String id) async {
    _guardOnline();
    final tableEn = kTableEn[sheetName];
    if (tableEn == null) throw StateError('未配置表映射: $sheetName');
    await _ensure();
    await Supabase.instance.client.from(tableEn).delete().eq('id', id);
  }

  /// 删除指定英文表中某字段等于某值的记录（用于清理关联表）。
  Future<void> deleteWhere(String sheetName, String column, String value) async {
    _guardOnline();
    final tableEn = kTableEn[sheetName];
    if (tableEn == null) throw StateError('未配置表映射: $sheetName');
    await _ensure();
    await Supabase.instance.client
        .from(tableEn)
        .delete()
        .eq(column, value);
  }

  /// 插入一条操作日志到云端 operation_log（与桌面端共用同一真源）。
  /// 该表不在 [kTableEn] 映射内，直接用英文表名插入。
  Future<void> upsertOperationLog(Map<String, dynamic> row) async {
    _guardOnline();
    await _ensure();
    final payload = <String, dynamic>{...row};
    // 让云端数据库生成 ts（Unix 秒），避免移动端本地时间与云端偏差。
    payload.remove('ts');
    await Supabase.instance.client.from('operation_log').insert(payload);
  }

  /// 离线守卫：离线时抛 [OfflineException]（调用方捕获后提示「当前离线，仅可浏览」）。
  void _guardOnline() {
    if (!ConnectivityService.instance.isOnline) {
      throw OfflineException();
    }
  }
}

/// 离线写入被拒异常（B1 只读缓存：离线仅可浏览，不可写入）。
class OfflineException implements Exception {
  @override
  String toString() => '当前离线，仅可浏览';
}
