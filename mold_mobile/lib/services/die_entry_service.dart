/// 牙板录入服务：新增/编辑/删除牙板主记录、新增入库/领用记录。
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

/// 业务序列名与 ID 前缀（对齐桌面端 get_sheet_prefix）。
const Map<String, String> kDieSeqByTable = {
  '牙板信息表': 'die', // 前缀 YB
  '牙板入库记录': 'die_in', // 前缀 YG
  '牙板领用记录': 'die_out', // 前缀 YL
};
const Map<String, String> kDiePrefixByTable = {
  '牙板信息表': 'YB',
  '牙板入库记录': 'YG',
  '牙板领用记录': 'YL',
};

class DieEntryService {
  DieEntryService._();
  static final DieEntryService instance = DieEntryService._();

  SupabaseClient? _client;

  SupabaseClient get _supabase =>
      _client ??= builtInSupabaseClient();

  /// 生成指定表的新 ID。优先云端 next_id RPC（跨端唯一），失败回退本地序号。
  Future<String> nextIdFor(TableDef table) async {
    final prefix = kDiePrefixByTable[table.name] ?? 'ID';
    final seqName = kDieSeqByTable[table.name] ?? 'die';
    // 云端优先
    final cloud = await _supabase.nextId(seqName, prefix);
    if (cloud != null) return cloud;
    // 本地回退：基于当前本地表数据计算
    final rows = await DbService.instance.rowsOf(table);
    return DbService.instance.generateSeqId(prefix, rows);
  }

  /// 新增/编辑牙板主记录。
  /// [existingId] 为空表示新增；否则为编辑（做排除自身重复检测）。
  /// 返回新记录行（含 id）。
  Future<Map<String, Object?>> saveDie(
    Map<String, String> form, {
    String? existingId,
  }) async {
    final isEdit = existingId != null && existingId.isNotEmpty;
    final id = isEdit ? existingId : await nextIdFor(Tables.dieInfo);
    final row = <String, Object?>{'id': id, ...form};

    // 重复检测：完全重复阻止；近似重复抛错提示。
    final all = await DbService.instance.rowsOf(Tables.dieInfo);
    final dup =
        findDieDuplicate(row, all, excludeId: isEdit ? existingId : '');
    if (dup != null && dup.kind == 'exact') {
      throw DieDuplicateException(existingId: '${dup.record['id'] ?? ''}');
    }

    // 先写云端（新增用纯 INSERT，同 id 冲突抛错不覆盖；编辑按主键覆盖）
    await _supabase.upsertRow(Tables.dieInfo.name, {...form, 'id': id},
        insert: !isEdit);
    // 再写本地副本（新增先查重）
    await DbService.instance.insertRow(Tables.dieInfo, row, strict: !isEdit);
    // 同步库存汇总里的名称（若有）
    try {
      await _upsertStockName(id, form['name'] ?? '');
    } catch (_) {}

    _bump();
    _logOperation(
      Tables.dieInfo.name,
      isEdit ? 'update' : 'add',
      id,
      '${isEdit ? '修改' : '新增'}牙板：${form['name'] ?? id}',
    );
    return row;
  }

  /// 删除牙板主记录（云端 + 本地）。
  Future<void> deleteDie(String id) async {
    await _supabase.deleteRow(Tables.dieInfo.name, id);
    await DbService.instance.deleteRow(Tables.dieInfo, id);
    // 同步清理本地库存汇总行
    try {
      await DbService.instance.rawDelete(
          'DELETE FROM "牙板库存汇总" WHERE dieId = ?', [id]);
    } catch (_) {}
    _bump();
    _logOperation(Tables.dieInfo.name, 'delete', id, '删除牙板：$id');
  }

  /// 新增牙板入库记录；[status] 默认 '已到货'（计入库存）。
  Future<Map<String, Object?>> addDieIn({
    required String dieId,
    required String quantity,
    String orderDate = '',
    String status = '已到货',
    String remark = '',
  }) async {
    final id = await nextIdFor(Tables.dieIn);
    final form = <String, String>{
      'id': id,
      'dieId': dieId,
      'quantity': quantity,
      'orderDate': orderDate,
      'status': status,
      'remark': remark,
    };
    // 入库记录为新增：纯 INSERT + 本地查重，同 id 冲突报错不覆盖。
    await _supabase.upsertRow(Tables.dieIn.name, form, insert: true);
    await DbService.instance.insertRow(Tables.dieIn, form, strict: true);
    await _refreshStock(dieId);
    _bump();
    _logOperation(
      Tables.dieIn.name,
      'add',
      id,
      '新增牙板入库：数量 $quantity（归属 $dieId）',
    );
    return {'id': id, ...form};
  }

  /// 新增牙板领用记录。
  Future<Map<String, Object?>> addDieOut({
    required String dieId,
    required String user,
    required String quantity,
    String useDate = '',
    String remark = '',
  }) async {
    final id = await nextIdFor(Tables.dieOut);
    final form = <String, String>{
      'id': id,
      'dieId': dieId,
      'user': user,
      'quantity': quantity,
      'useDate': useDate,
      'remark': remark,
    };
    // 领用记录为新增：纯 INSERT + 本地查重，同 id 冲突报错不覆盖。
    await _supabase.upsertRow(Tables.dieOut.name, form, insert: true);
    await DbService.instance.insertRow(Tables.dieOut, form, strict: true);
    await _refreshStock(dieId);
    _bump();
    _logOperation(
      Tables.dieOut.name,
      'add',
      id,
      '新增牙板领用：领用 $user，数量 $quantity（归属 $dieId）',
    );
    return {'id': id, ...form};
  }

  /// 录入后同步库存汇总名称（对齐本地库存表）。
  Future<void> _upsertStockName(String dieId, String name) async {
    final db = DbService.instance;
    final rows = await db.queryWhere(
      Tables.dieStock,
      where: 'dieId = ?',
      whereArgs: [dieId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await db.rawUpdate(
      'UPDATE "牙板库存汇总" SET name = ? WHERE dieId = ?',
      [name, dieId],
    );
  }

  /// 重算指定牙板库存并同步云端「牙板库存汇总」表。
  Future<void> _refreshStock(String dieId) async {
    final db = DbService.instance;
    final info = await db.rowById(Tables.dieInfo, dieId);
    final name = '${info?['name'] ?? ''}';
    final safety = '${info?['safetyStock'] ?? ''}';
    final stock = await db.recomputeDieStock(
      dieId,
      infoName: name,
      safetyStock: safety,
    );
    // 同步云端库存汇总
    try {
      final payload = <String, String>{
        'dieId': dieId,
        'name': '${stock['name'] ?? ''}',
        'currentStock': '${stock['currentStock'] ?? ''}',
        'safetyStock': '${stock['safetyStock'] ?? ''}',
        'status': '${stock['status'] ?? ''}',
      };
      await _supabase.upsertRow(Tables.dieStock.name, payload);
    } catch (_) {}
  }

  void _bump() => SyncService.instance.bumpVersion();

  /// 记录操作日志（尽力而为，异步不阻塞）。
  void _logOperation(String tableName, String operation, String recordId, String summary) {
    OperationLogService.instance.log(tableName, operation, recordId, summary);
  }
}

/// 完全重复异常：云端/本地均存在完全相同牙板。
class DieDuplicateException implements Exception {
  final String existingId;
  DieDuplicateException({this.existingId = ''});

  @override
  String toString() => existingId.isNotEmpty
      ? '已存在完全相同牙板（编号：$existingId），请勿重复保存'
      : '已存在完全相同牙板，请勿重复保存';
}
