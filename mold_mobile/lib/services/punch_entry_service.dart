/// 冲头录入服务：新增/编辑/删除冲头主记录、新增入库/领用记录。
///
/// 数据流（云端为真源）：
///   1) 生成唯一 ID（优先云端 next_id RPC，失败回退本地序号）。
///   2) 主记录做重复检测（对齐桌面端）。
///   3) 先写云端 Supabase，成功后再写本地 SQLite 副本，最后重算库存并通知刷新。
library;

import '../core/constants.dart';
import '../data/db_service.dart';
import '../utils/die_normalize.dart';
import 'operation_log_service.dart';
import 'supabase_client.dart';
import 'supabase_config.dart';
import 'sync_service.dart';

/// 冲头表：序列名与 ID 前缀（对齐桌面端 get_sheet_prefix）。
const Map<String, String> kPunchSeqByTable = {
  '冲头信息表': 'punch', // 前缀 CT
  '冲头入库记录': 'punch_in', // 前缀 CG
  '冲头领用记录': 'punch_out', // 前缀 CL
};
const Map<String, String> kPunchPrefixByTable = {
  '冲头信息表': 'CT',
  '冲头入库记录': 'CG',
  '冲头领用记录': 'CL',
};

class PunchEntryService {
  PunchEntryService._();
  static final PunchEntryService instance = PunchEntryService._();

  SupabaseClient? _client;

  SupabaseClient get _supabase =>
      _client ??= builtInSupabaseClient();

  /// 生成指定表的新 ID。优先云端 next_id RPC（跨端唯一），失败回退本地序号。
  Future<String> nextIdFor(TableDef table) async {
    final prefix = kPunchPrefixByTable[table.name] ?? 'ID';
    final seqName = kPunchSeqByTable[table.name] ?? 'punch';
    // 云端优先
    final cloud = await _supabase.nextId(seqName, prefix);
    if (cloud != null) return cloud;
    // 本地回退：基于当前本地表数据计算
    final rows = await DbService.instance.rowsOf(table);
    return DbService.instance.generateSeqId(prefix, rows);
  }

  /// 新增/编辑冲头主记录。
  /// [existingId] 为空表示新增；否则为编辑（做排除自身重复检测）。
  Future<Map<String, Object?>> savePunch(
    Map<String, String> form, {
    String? existingId,
  }) async {
    final isEdit = existingId != null && existingId.isNotEmpty;
    final id = isEdit ? existingId : await nextIdFor(Tables.punchInfo);
    final row = <String, Object?>{'id': id, ...form};

    // 重复检测：完全重复阻止；近似重复抛错提示。
    final all = await DbService.instance.rowsOf(Tables.punchInfo);
    final dup =
        findPunchDuplicate(row, all, excludeId: isEdit ? existingId : '');
    if (dup != null && dup.kind == 'exact') {
      throw PunchDuplicateException(existingId: '${dup.record['id'] ?? ''}');
    }

    // 先写云端（新增用纯 INSERT，同 id 冲突抛错不覆盖；编辑按主键覆盖）
    await _supabase.upsertRow(Tables.punchInfo.name, {...form, 'id': id},
        insert: !isEdit);
    // 再写本地副本（新增先查重）
    await DbService.instance
        .insertRow(Tables.punchInfo, row, strict: !isEdit);
    // 同步库存汇总里的名称（若有）
    try {
      await _upsertStockName(id, form['name'] ?? '');
    } catch (_) {}

    _bump();
    _logOperation(
      Tables.punchInfo.name,
      isEdit ? 'update' : 'add',
      id,
      '${isEdit ? '修改' : '新增'}冲头：${form['name'] ?? id}',
    );
    return row;
  }

  /// 删除冲头主记录（云端 + 本地）。
  Future<void> deletePunch(String id) async {
    await _supabase.deleteRow(Tables.punchInfo.name, id);
    await DbService.instance.deleteRow(Tables.punchInfo, id);
    // 同步清理本地库存汇总行
    try {
      await DbService.instance.rawDelete(
          'DELETE FROM "冲头库存汇总" WHERE punchId = ?', [id]);
    } catch (_) {}
    _bump();
    _logOperation(Tables.punchInfo.name, 'delete', id, '删除冲头：$id');
  }

  /// 新增冲头入库记录；[status] 默认 '已到货'（计入库存）。
  Future<Map<String, Object?>> addPunchIn({
    required String punchId,
    required String quantity,
    String orderDate = '',
    String status = '已到货',
    String remark = '',
  }) async {
    final id = await nextIdFor(Tables.punchIn);
    final form = <String, String>{
      'id': id,
      'punchId': punchId,
      'quantity': quantity,
      'orderDate': orderDate,
      'status': status,
      'remark': remark,
    };
    // 入库记录为新增：纯 INSERT + 本地查重，同 id 冲突报错不覆盖。
    await _supabase.upsertRow(Tables.punchIn.name, form, insert: true);
    await DbService.instance.insertRow(Tables.punchIn, form, strict: true);
    await _refreshStock(punchId);
    _bump();
    _logOperation(
      Tables.punchIn.name,
      'add',
      id,
      '新增冲头入库：数量 $quantity（归属 $punchId）',
    );
    return {'id': id, ...form};
  }

  /// 新增冲头领用记录。
  Future<Map<String, Object?>> addPunchOut({
    required String punchId,
    required String user,
    required String quantity,
    String useDate = '',
    String remark = '',
  }) async {
    final id = await nextIdFor(Tables.punchOut);
    final form = <String, String>{
      'id': id,
      'punchId': punchId,
      'user': user,
      'quantity': quantity,
      'useDate': useDate,
      'remark': remark,
    };
    // 领用记录为新增：纯 INSERT + 本地查重，同 id 冲突报错不覆盖。
    await _supabase.upsertRow(Tables.punchOut.name, form, insert: true);
    await DbService.instance.insertRow(Tables.punchOut, form, strict: true);
    await _refreshStock(punchId);
    _bump();
    _logOperation(
      Tables.punchOut.name,
      'add',
      id,
      '新增冲头领用：领用 $user，数量 $quantity（归属 $punchId）',
    );
    return {'id': id, ...form};
  }

  /// 录入后同步库存汇总名称（对齐本地库存表）。
  Future<void> _upsertStockName(String punchId, String name) async {
    final db = DbService.instance;
    final rows = await db.queryWhere(
      Tables.punchStock,
      where: 'punchId = ?',
      whereArgs: [punchId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await db.rawUpdate(
      'UPDATE "冲头库存汇总" SET name = ? WHERE punchId = ?',
      [name, punchId],
    );
  }

  /// 重算指定冲头库存并同步云端「冲头库存汇总」表。
  Future<void> _refreshStock(String punchId) async {
    final db = DbService.instance;
    final info = await db.rowById(Tables.punchInfo, punchId);
    final name = '${info?['name'] ?? ''}';
    final safety = '${info?['safetyStock'] ?? ''}';
    final stock = await db.recomputePunchStock(
      punchId,
      infoName: name,
      safetyStock: safety,
    );
    // 同步云端库存汇总
    try {
      final payload = <String, String>{
        'punchId': punchId,
        'name': '${stock['name'] ?? ''}',
        'currentStock': '${stock['currentStock'] ?? ''}',
        'safetyStock': '${stock['safetyStock'] ?? ''}',
        'status': '${stock['status'] ?? ''}',
      };
      await _supabase.upsertRow(Tables.punchStock.name, payload);
    } catch (_) {}
  }

  void _bump() => SyncService.instance.bumpVersion();

  /// 记录操作日志（尽力而为，异步不阻塞）。
  void _logOperation(String tableName, String operation, String recordId, String summary) {
    OperationLogService.instance.log(tableName, operation, recordId, summary);
  }
}

/// 完全重复异常：云端/本地均存在完全相同冲头。
class PunchDuplicateException implements Exception {
  final String existingId;
  PunchDuplicateException({this.existingId = ''});

  @override
  String toString() => existingId.isNotEmpty
      ? '已存在完全相同冲头（编号：$existingId），请勿重复保存'
      : '已存在完全相同冲头，请勿重复保存';
}
