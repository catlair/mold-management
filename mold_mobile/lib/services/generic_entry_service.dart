/// 通用业务录入服务：为皮带/主模具/剪刀/上冲等配置化业务提供
/// 新增/编辑/删除主记录、新增入库/使用记录能力。
///
/// 数据流（云端为真源）：
///   1) 生成唯一 ID（优先云端 next_id RPC，失败回退本地序号）。
///   2) 先写云端 Supabase，成功后再写本地 SQLite 副本，最后重算库存并通知刷新。
library;

import '../core/business_entry_config.dart';
import '../core/constants.dart';
import '../data/db_service.dart';
import 'operation_log_service.dart';
import 'supabase_client.dart';
import 'supabase_config.dart';
import 'sync_service.dart';

class GenericEntryService {
  GenericEntryService._();
  static final GenericEntryService instance = GenericEntryService._();

  SupabaseClient? _client;
  SupabaseClient get _supabase => _client ??= builtInSupabaseClient();

  /// 生成指定表的新 ID。优先云端 next_id RPC（跨端唯一），失败回退本地序号。
  Future<String> nextIdFor(BusinessEntryConfig config, TableDef table,
      String prefix) async {
    final seqName = _seqFor(config, table);
    final cloud = await _supabase.nextId(seqName, prefix);
    if (cloud != null) return cloud;
    final rows = await DbService.instance.rowsOf(table);
    return DbService.instance.generateSeqId(prefix, rows);
  }

  String _seqFor(BusinessEntryConfig config, TableDef table) {
    if (table.name == config.inTable.name) return config.inSeqName;
    if (table.name == config.outTable.name) return config.outSeqName;
    return config.seqName;
  }

  /// 新增/编辑主记录。
  Future<Map<String, Object?>> saveInfo(
    BusinessEntryConfig config,
    Map<String, String> form, {
    String? existingId,
  }) async {
    final isEdit = existingId != null && existingId.isNotEmpty;
    final id = isEdit
        ? existingId
        : await nextIdFor(config, config.infoTable, config.infoPrefix);
    final row = <String, Object?>{'id': id, ...form};

    // 先写云端（新增用纯 INSERT，同 id 冲突抛错不覆盖；编辑按主键覆盖）
    await _supabase.upsertRow(config.infoTable.name, {...form, 'id': id},
        insert: !isEdit);
    // 再写本地副本（新增先查重）
    await DbService.instance
        .insertRow(config.infoTable, row, strict: !isEdit);
    // 同步库存汇总里的名称（若有）
    try {
      await _upsertStockName(config, id, form['name'] ?? '');
    } catch (_) {}

    _bump();
    _logOperation(
      config.infoTable.name,
      isEdit ? 'update' : 'add',
      id,
      '${isEdit ? '修改' : '新增'}${config.infoTable.name}：${form['name'] ?? id}',
    );
    return row;
  }

  /// 删除主记录（云端 + 本地）。
  Future<void> deleteInfo(BusinessEntryConfig config, String id) async {
    await _supabase.deleteRow(config.infoTable.name, id);
    await DbService.instance.deleteRow(config.infoTable, id);
    try {
      await DbService.instance.rawDelete(
          'DELETE FROM "${config.stockTable.name}" WHERE "${config.stockIdKey}" = ?',
          [id]);
    } catch (_) {}
    _bump();
    _logOperation(config.infoTable.name, 'delete', id, '删除${config.infoTable.name}：$id');
  }

  /// 新增入库记录；[status] 默认 '已到货'（计入库存）。
  Future<Map<String, Object?>> addIn(
    BusinessEntryConfig config, {
    required String itemId,
    required String quantity,
    String orderDate = '',
    String status = '已到货',
    String remark = '',
  }) async {
    final id =
        await nextIdFor(config, config.inTable, config.inPrefix);
    final form = <String, String>{
      'id': id,
      config.itemIdKey: itemId,
      'quantity': quantity,
      'orderDate': orderDate,
      'status': status,
      'remark': remark,
    };
    // 入库记录为新增：纯 INSERT + 本地查重，同 id 冲突报错不覆盖。
    await _supabase.upsertRow(config.inTable.name, form, insert: true);
    await DbService.instance.insertRow(config.inTable, form, strict: true);
    await _refreshStock(config, itemId);
    _bump();
    _logOperation(
      config.inTable.name,
      'add',
      id,
      '新增${config.inTable.name}：数量 $quantity（归属 $itemId）',
    );
    return {'id': id, ...form};
  }

  /// 新增使用记录。
  Future<Map<String, Object?>> addOut(
    BusinessEntryConfig config, {
    required String itemId,
    required String user,
    required String quantity,
    String useDate = '',
    String remark = '',
  }) async {
    final id =
        await nextIdFor(config, config.outTable, config.outPrefix);
    final form = <String, String>{
      'id': id,
      config.itemIdKey: itemId,
      'user': user,
      'quantity': quantity,
      'useDate': useDate,
      'remark': remark,
    };
    // 使用记录为新增：纯 INSERT + 本地查重，同 id 冲突报错不覆盖。
    await _supabase.upsertRow(config.outTable.name, form, insert: true);
    await DbService.instance.insertRow(config.outTable, form, strict: true);
    await _refreshStock(config, itemId);
    _bump();
    _logOperation(
      config.outTable.name,
      'add',
      id,
      '新增${config.outTable.name}：领用 $user，数量 $quantity（归属 $itemId）',
    );
    return {'id': id, ...form};
  }

  /// 录入后同步库存汇总名称（对齐本地库存表）。
  Future<void> _upsertStockName(
      BusinessEntryConfig config, String itemId, String name) async {
    final db = DbService.instance;
    final rows = await db.queryWhere(
      config.stockTable,
      where: '"${config.stockIdKey}" = ?',
      whereArgs: [itemId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await db.rawUpdate(
      'UPDATE "${config.stockTable.name}" SET name = ? WHERE "${config.stockIdKey}" = ?',
      [name, itemId],
    );
  }

  /// 重算指定项库存并同步云端库存汇总表。
  Future<void> _refreshStock(BusinessEntryConfig config, String itemId) async {
    final db = DbService.instance;
    final info = await db.rowById(config.infoTable, itemId);
    final name = '${info?['name'] ?? ''}';
    final safety = '${info?['safetyStock'] ?? ''}';
    final stock = await db.recomputeStock(
      itemIdKey: config.itemIdKey,
      inTable: config.inTable,
      outTable: config.outTable,
      stockTable: config.stockTable,
      stockIdKey: config.stockIdKey,
      itemId: itemId,
      infoName: name,
      safetyStock: safety,
    );
    try {
      final payload = <String, String>{
        config.stockIdKey: itemId,
        'name': '${stock['name'] ?? ''}',
        'currentStock': '${stock['currentStock'] ?? ''}',
        'safetyStock': '${stock['safetyStock'] ?? ''}',
        'status': '${stock['status'] ?? ''}',
      };
      await _supabase.upsertRow(config.stockTable.name, payload);
    } catch (_) {}
  }

  void _bump() => SyncService.instance.bumpVersion();

  /// 记录操作日志（尽力而为，异步不阻塞）。
  void _logOperation(String tableName, String operation, String recordId, String summary) {
    // 避免阻塞主流程：fire-and-forget
    OperationLogService.instance.log(tableName, operation, recordId, summary);
  }
}
