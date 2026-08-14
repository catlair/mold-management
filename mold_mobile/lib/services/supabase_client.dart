/// Supabase（官方 supabase_flutter SDK）客户端：从云端真源拉取业务数据。
///
/// 移动端通过官方 SDK + key 读取云端（与桌面端双写同一真源），
/// 拉取结果写入本地 SQLite 供只读浏览；本地保留副本（云端不可用时可离线查看）。
library;

import 'package:supabase_flutter/supabase_flutter.dart' hide SupabaseClient;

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
  String get _key => credential.secretKey.trim();

  /// 初始化官方 SDK（全局单例，已初始化则复用）。
  Future<void> _ensure() async {
    if (!Supabase.instance.isInitialized) {
      await Supabase.initialize(
        url: _url,
        publishableKey: _key,
      );
    }
  }

  /// 拉取单张表全部数据（camelCase 列名）。
  Future<List<Map<String, String>>> pullTable(String sheetName) async {
    final tableEn = kTableEn[sheetName];
    if (tableEn == null) return const [];
    await _ensure();
    final data = await Supabase.instance.client.from(tableEn).select();
    final out = <Map<String, String>>[];
    for (final item in data) {
      final row = <String, String>{};
      item.forEach((k, v) {
        row[k] = v == null ? '' : v.toString();
      });
      out.add(row);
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
}
