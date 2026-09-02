/// IndexedDB 数据层（Web / PWA 平台，B1 只读缓存方案）。
///
/// 与 io 端（db_service_io.dart）共享同一 DbService 接口（经 db_service.dart
/// 条件导出），业务调用方零改动。数据语义：
///   - 真源在 Supabase 云端；本地 IndexedDB 仅作离线只读缓存（B1 方案）。
///   - 写操作（insertRow/deleteRow/upsertRows/rawDelete/rawUpdate）在 Web
///     端同样会更新本地缓存（在线时由同步/业务服务先写云端再落本地）；
///     离线时业务层已禁用写入口。
///
/// 存储策略：单 store「tables」，每条记录 key=中文表名，value={'rows':[...]}，
/// 整表读写。业务数据量（模具厂每表数千行级）下读写开销可接受；查询在内存中完成，
/// JOIN 查询（关联表）以内存关联实现，与 io 端 SQL 语义对齐。
library;

import 'package:sembast_web/sembast_web.dart';

import '../core/constants.dart';

class DbService {
  DbService._();
  static final DbService instance = DbService._();

  static const _dbName = 'mold_data_cache';
  static const _storeName = 'tables';
  static const _rowsKey = 'rows';
  /// 同步完成的标记记录 key（用于判断是否有缓存数据）。
  static const _hasDataKey = '_has_data';

  Database? _db;
  bool _open = false;
  bool _hasData = false;

  StoreRef<String, Map<String, Object?>> get _store =>
      stringMapStoreFactory.store(_storeName);

  /// Web 端无文件路径概念。
  String? get dbPath => null;

  /// 是否有本地缓存数据（已至少成功同步过一次）。
  bool get hasDatabase => _open && _hasData;
  bool get isOpen => _open;

  /// 打开 IndexedDB 缓存库（不存在则自动创建）。
  Future<bool> open({String? path}) async {
    if (_open) return true;
    _db = await databaseFactoryWeb.openDatabase(_dbName);
    _open = true;
    _hasData = await _store.record(_hasDataKey).exists(_db!);
    return true;
  }

  /// Web 端同步前打开缓存库：IndexedDB 无需文件预创建，等价 open()。
  Future<bool> openForSync() => open();

  Future<void> close() async {
    await _db?.close();
    _db = null;
    _open = false;
    _hasData = false;
  }

  // ==================== 基础读写 ====================

  Future<List<Map<String, Object?>>> queryAll(TableDef table) async =>
      _readTable(table.name);

  Future<List<Map<String, Object?>>> queryWhere(
    TableDef table, {
    String? where,
    List<Object?>? whereArgs,
    int? limit,
  }) async {
    var rows = await _readTable(table.name);
    if (where != null && whereArgs != null && whereArgs.isNotEmpty) {
      final col = _parseWhereColumn(where);
      if (col != null) {
        final value = '${whereArgs.first ?? ''}';
        rows = rows.where((r) => '${r[col] ?? ''}' == value).toList();
      }
    }
    if (limit != null && rows.length > limit) {
      rows = rows.sublist(0, limit);
    }
    return rows;
  }

  Future<int> count(TableDef table) async =>
      (await _readTable(table.name)).length;

  /// 各主信息表行数（首页概览）。
  Future<Map<String, int>> overviewCounts() async {
    final out = <String, int>{};
    for (final t in [
      Tables.screwSpec,
      Tables.punchInfo,
      Tables.dieInfo,
      Tables.beltInfo,
      Tables.mainMoldInfo,
      Tables.scissorInfo,
      Tables.upperPunchInfo,
    ]) {
      out[t.name] = (await _readTable(t.name)).length;
    }
    return out;
  }

  /// 螺丝关联的冲头列表（内存 JOIN 冲头信息表 + LEFT JOIN 库存汇总）。
  Future<List<Map<String, Object?>>> screwPunches(String screwId) async {
    final rels = await _readTable(Tables.punchRel.name);
    final punches = await _readTable(Tables.punchInfo.name);
    final stocks = await _readTable(Tables.punchStock.name);
    final pById = <String, Map<String, Object?>>{
      for (final p in punches) '${p['id'] ?? ''}': p,
    };
    final sByPunch = <String, Map<String, Object?>>{
      for (final s in stocks) '${s['punchId'] ?? ''}': s,
    };
    final out = <Map<String, Object?>>[];
    for (final r in rels) {
      if ('${r['screwSpecId'] ?? ''}' != screwId) continue;
      final p = pById['${r['punchId'] ?? ''}'];
      if (p == null) continue;
      final s = sByPunch['${p['id'] ?? ''}'];
      final merged = Map<String, Object?>.from(p);
      if (s != null) {
        merged['currentStock'] = s['currentStock'];
        merged['stockStatus'] = s['status'];
      }
      out.add(merged);
    }
    return out;
  }

  /// 螺丝关联的牙板列表（内存 JOIN 牙板信息表 + LEFT JOIN 库存汇总）。
  Future<List<Map<String, Object?>>> screwDies(String screwId) async {
    final rels = await _readTable(Tables.dieRel.name);
    final dies = await _readTable(Tables.dieInfo.name);
    final stocks = await _readTable(Tables.dieStock.name);
    final dById = <String, Map<String, Object?>>{
      for (final d in dies) '${d['id'] ?? ''}': d,
    };
    final sByDie = <String, Map<String, Object?>>{
      for (final s in stocks) '${s['dieId'] ?? ''}': s,
    };
    final out = <Map<String, Object?>>[];
    for (final r in rels) {
      if ('${r['screwSpecId'] ?? ''}' != screwId) continue;
      final d = dById['${r['dieId'] ?? ''}'];
      if (d == null) continue;
      final s = sByDie['${d['id'] ?? ''}'];
      final merged = Map<String, Object?>.from(d);
      if (s != null) {
        merged['currentStock'] = s['currentStock'];
        merged['stockStatus'] = s['status'];
      }
      out.add(merged);
    }
    return out;
  }

  /// 指定冲头关联的螺丝规格列表（反向关联，冲头 → 螺丝）。
  Future<List<Map<String, Object?>>> punchesScrews(String punchId) async {
    final rels = await _readTable(Tables.punchRel.name);
    final screws = await _readTable(Tables.screwSpec.name);
    final sById = <String, Map<String, Object?>>{
      for (final s in screws) '${s['id'] ?? ''}': s,
    };
    final out = <Map<String, Object?>>[];
    for (final r in rels) {
      if ('${r['punchId'] ?? ''}' != punchId) continue;
      final s = sById['${r['screwSpecId'] ?? ''}'];
      if (s != null) out.add(s);
    }
    out.sort((a, b) => '${a['id'] ?? ''}'.compareTo('${b['id'] ?? ''}'));
    return out;
  }

  /// 指定牙板关联的螺丝规格列表（反向关联，牙板 → 螺丝）。
  Future<List<Map<String, Object?>>> diesScrews(String dieId) async {
    final rels = await _readTable(Tables.dieRel.name);
    final screws = await _readTable(Tables.screwSpec.name);
    final sById = <String, Map<String, Object?>>{
      for (final s in screws) '${s['id'] ?? ''}': s,
    };
    final out = <Map<String, Object?>>[];
    for (final r in rels) {
      if ('${r['dieId'] ?? ''}' != dieId) continue;
      final s = sById['${r['screwSpecId'] ?? ''}'];
      if (s != null) out.add(s);
    }
    out.sort((a, b) => '${a['id'] ?? ''}'.compareTo('${b['id'] ?? ''}'));
    return out;
  }

  /// 冲头信息 + 当前库存/状态（内存 LEFT JOIN 冲头库存汇总）。
  Future<List<Map<String, Object?>>> punchWithStock() async {
    final punches = await _readTable(Tables.punchInfo.name);
    final stocks = await _readTable(Tables.punchStock.name);
    final sByPunch = <String, Map<String, Object?>>{
      for (final s in stocks) '${s['punchId'] ?? ''}': s,
    };
    final out = <Map<String, Object?>>[];
    for (final p in punches) {
      final s = sByPunch['${p['id'] ?? ''}'];
      final merged = Map<String, Object?>.from(p);
      if (s != null) {
        merged['currentStock'] = s['currentStock'];
        merged['stockStatus'] = s['status'];
      }
      out.add(merged);
    }
    return out;
  }

  /// 牙板信息 + 当前库存/状态（内存 LEFT JOIN 牙板库存汇总）。
  Future<List<Map<String, Object?>>> dieWithStock() async {
    final dies = await _readTable(Tables.dieInfo.name);
    final stocks = await _readTable(Tables.dieStock.name);
    final sByDie = <String, Map<String, Object?>>{
      for (final s in stocks) '${s['dieId'] ?? ''}': s,
    };
    final out = <Map<String, Object?>>[];
    for (final d in dies) {
      final s = sByDie['${d['id'] ?? ''}'];
      final merged = Map<String, Object?>.from(d);
      if (s != null) {
        merged['currentStock'] = s['currentStock'];
        merged['stockStatus'] = s['status'];
      }
      out.add(merged);
    }
    return out;
  }

  /// 读取指定中文表全部行（供 ID 生成与重复检测）。
  Future<List<Map<String, Object?>>> rowsOf(TableDef table) =>
      queryAll(table);

  /// 查询某表的单行（按 id）。
  Future<Map<String, Object?>?> rowById(TableDef table, String id) async {
    final rows = await _readTable(table.name);
    for (final r in rows) {
      if ('${r['id'] ?? ''}' == id) return r;
    }
    return null;
  }

  /// 插入一行。仅写入表定义内的列。
  /// [strict] 为 true 时（新增场景）：若本地已存在相同 id 则抛异常，
  /// 不覆盖旧数据（编辑场景传 false，保持覆盖语义）。
  Future<void> insertRow(TableDef table, Map<String, Object?> row,
      {bool strict = false}) async {
    final allowed = table.keys;
    final filtered = row.entries.where((e) => allowed.contains(e.key)).toList();
    if (filtered.isEmpty) return;
    final newRow = Map<String, Object?>.fromEntries(filtered);
    final rows = await _readTable(table.name);
    if (strict) {
      final id = '${newRow['id'] ?? ''}';
      if (id.isNotEmpty) {
        for (final r in rows) {
          if ('${r['id'] ?? ''}' == id) {
            throw StateError('本地已存在相同 ID：$id，请刷新后重试');
          }
        }
      }
    }
    final id = '${newRow['id'] ?? ''}';
    if (id.isNotEmpty) {
      rows.removeWhere((r) => '${r['id'] ?? ''}' == id);
    }
    rows.add(newRow);
    await _writeTable(table.name, rows);
  }

  /// 删除表中指定 id 的行。
  Future<void> deleteRow(TableDef table, String id) async {
    final rows = await _readTable(table.name);
    rows.removeWhere((r) => '${r['id'] ?? ''}' == id);
    await _writeTable(table.name, rows);
  }

  /// 批量按 id 覆盖插入（增量同步 upsert 语义）：与 [insertRow] 同列过滤，
  /// 忽略 updated_at 等云端同步字段。整表替换写入。
  Future<void> upsertRows(
      String tableName, List<Map<String, String>> rows) async {
    if (rows.isEmpty) return;
    final allowed = _allowedKeys(tableName);
    final existing = await _readTable(tableName);
    for (final row in rows) {
      if (row.isEmpty) continue;
      final filtered = row.entries
          .where((e) => allowed.contains(e.key))
          .map((e) => MapEntry(e.key, e.value as Object?))
          .toList();
      if (filtered.isEmpty) continue;
      final newRow = Map<String, Object?>.fromEntries(filtered);
      final id = '${newRow['id'] ?? ''}';
      if (id.isNotEmpty) {
        existing.removeWhere((r) => '${r['id'] ?? ''}' == id);
      }
      existing.add(newRow);
    }
    await _writeTable(tableName, existing);
  }

  /// 执行一条 DELETE 语句（用于清理关联表/库存汇总等场景）。
  /// 支持模式：`DELETE FROM "表名"` 或 `DELETE FROM "表名" WHERE col = ?`。
  Future<int> rawDelete(String sql, [List<Object?>? args]) async {
    final table = _extractTableName(sql);
    if (table == null) throw StateError('不支持的 DELETE SQL: $sql');
    final rows = await _readTable(table);
    final whereCol = _extractWhereColumn(sql);
    final before = rows.length;
    if (whereCol != null && args != null && args.isNotEmpty) {
      final value = '${args.first ?? ''}';
      rows.removeWhere((r) => '${r[whereCol] ?? ''}' == value);
    } else {
      rows.clear();
    }
    await _writeTable(table, rows);
    return before - rows.length;
  }

  /// 删除对账：删除表中不在 cloudIds 内的行（云端为真源）。返回删除行数。
  /// 增量同步的删除传播此前缺失，云端已删的行会在本地永久保留。
  Future<int> pruneAbsentIds(String tableName, Set<String> cloudIds) async {
    final rows = await _readTable(tableName);
    final missing = rows
        .map((r) => '${r['id'] ?? ''}')
        .where((id) => id.isNotEmpty && !cloudIds.contains(id))
        .toList();
    rows.removeWhere((r) => !cloudIds.contains('${r['id'] ?? ''}'));
    await _writeTable(tableName, rows);
    return missing.length;
  }

  /// 执行一条 UPDATE 语句（用于同步库存汇总名称等场景）。
  /// 支持模式：`UPDATE "表名" SET col = ? WHERE col = ?`。
  Future<int> rawUpdate(String sql, [List<Object?>? args]) async {
    final table = _extractTableName(sql);
    if (table == null) throw StateError('不支持的 UPDATE SQL: $sql');
    final setCol = _extractSetColumn(sql);
    final whereCol = _extractWhereColumn(sql);
    if (setCol == null || whereCol == null || args == null || args.length < 2) {
      throw StateError('不支持的 UPDATE SQL: $sql');
    }
    final rows = await _readTable(table);
    final setValue = args[0];
    final whereValue = '${args[1] ?? ''}';
    var changed = 0;
    for (final r in rows) {
      if ('${r[whereCol] ?? ''}' == whereValue) {
        r[setCol] = setValue;
        changed++;
      }
    }
    if (changed > 0) {
      await _writeTable(table, rows);
    }
    return changed;
  }

  /// 重算指定牙板的库存汇总并写回本地「牙板库存汇总」表。
  Future<Map<String, Object?>> recomputeDieStock(
    String dieId, {
    String infoName = '',
    String safetyStock = '',
  }) {
    return recomputeStock(
      itemIdKey: 'dieId',
      inTable: Tables.dieIn,
      outTable: Tables.dieOut,
      stockTable: Tables.dieStock,
      stockIdKey: 'dieId',
      itemId: dieId,
      infoName: infoName,
      safetyStock: safetyStock,
    );
  }

  /// 重算指定冲头的库存汇总并写回本地「冲头库存汇总」表。
  Future<Map<String, Object?>> recomputePunchStock(
    String punchId, {
    String infoName = '',
    String safetyStock = '',
  }) {
    return recomputeStock(
      itemIdKey: 'punchId',
      inTable: Tables.punchIn,
      outTable: Tables.punchOut,
      stockTable: Tables.punchStock,
      stockIdKey: 'punchId',
      itemId: punchId,
      infoName: infoName,
      safetyStock: safetyStock,
    );
  }

  /// 通用库存重算：currentStock = 已到货入库合计 - 领用/使用合计
  /// （对齐桌面端 calculate_stock），写回本地库存汇总表并返回最新行。
  Future<Map<String, Object?>> recomputeStock({
    required String itemIdKey,
    required TableDef inTable,
    required TableDef outTable,
    required TableDef stockTable,
    required String stockIdKey,
    required String itemId,
    required String infoName,
    required String safetyStock,
  }) async {
    final inRows = await _readTable(inTable.name);
    var totalIn = 0;
    for (final r in inRows) {
      if ('${r[itemIdKey] ?? ''}' == itemId &&
          '${r['status'] ?? ''}' == '已到货') {
        final q = int.tryParse('${r['quantity'] ?? ''}');
        if (q != null) totalIn += q;
      }
    }
    final outRows = await _readTable(outTable.name);
    var totalOut = 0;
    for (final r in outRows) {
      if ('${r[itemIdKey] ?? ''}' == itemId) {
        final q = int.tryParse('${r['quantity'] ?? ''}');
        if (q != null) totalOut += q;
      }
    }
    final current = totalIn - totalOut;
    final safety = int.tryParse(safetyStock) ?? 0;
    final status = current < safety ? '需入库' : '安全';
    final stock = <String, Object?>{
      stockIdKey: itemId,
      'name': infoName,
      'currentStock': '$current',
      'safetyStock': safetyStock,
      'status': status,
    };
    await insertRow(stockTable, stock);
    return stock;
  }

  /// Web 端无文件备份概念（IndexedDB 自带持久化），返回 null（调用方已容错）。
  Future<String?> backupLocalDb({int keep = 10}) async => null;

  /// 生成序号型 ID：前缀 + 4 位序号（如 YB0001）。
  String generateSeqId(
    String prefix,
    List<Map<String, Object?>> rows, {
    String idKey = 'id',
  }) {
    var maxSeq = 0;
    for (final row in rows) {
      final id = '${row[idKey] ?? ''}';
      if (!id.startsWith(prefix)) continue;
      final rest = id.substring(prefix.length);
      if (rest.isEmpty ||
          rest.length > 4 ||
          !RegExp(r'^\d+$').hasMatch(rest)) {
        continue;
      }
      final n = int.tryParse(rest);
      if (n != null && n > maxSeq) maxSeq = n;
    }
    return '$prefix${(maxSeq + 1).toString().padLeft(4, '0')}';
  }

  /// 从 Supabase 拉取的数据整表替换写入 IndexedDB。
  /// [data] 为 中文表名 -> 行列表（camelCase 列，与桌面版 schema 一致）。
  /// 仅保留 Tables.all 固定 schema 的列（忽略 updated_at 等云端同步字段）。
  Future<Map<String, int>> importSupabaseData(
    Map<String, List<Map<String, String>>> data,
  ) async {
    final counts = <String, int>{};
    for (final entry in data.entries) {
      final table = entry.key;
      final rows = entry.value;
      final allowed = _allowedKeys(table);
      final cleanRows = <Map<String, Object?>>[];
      for (final row in rows) {
        if (row.isEmpty) continue;
        final filtered = row.entries
            .where((e) => allowed.contains(e.key))
            .map((e) => MapEntry(e.key, e.value as Object?))
            .toList();
        if (filtered.isEmpty) continue;
        cleanRows.add(Map<String, Object?>.fromEntries(filtered));
      }
      await _writeTable(table, cleanRows);
      counts[table] = rows.length;
    }
    // 写同步完成标记，供启动时判断是否有缓存数据。
    _hasData = true;
    await _store
        .record(_hasDataKey)
        .put(_db!, <String, Object?>{_rowsKey: _hasData});
    return counts;
  }

  // ==================== 内部工具 ====================

  /// 读取整表（返回副本；表不存在返回空列表）。
  Future<List<Map<String, Object?>>> _readTable(String tableName) async {
    final rec = await _store.record(tableName).get(_db!);
    if (rec == null) return [];
    final rawRows = rec[_rowsKey];
    if (rawRows is List) {
      return rawRows
          .whereType<Map>()
          .map((e) => Map<String, Object?>.from(e))
          .toList();
    }
    return [];
  }

  /// 整表写入（单个 store 记录）。
  Future<void> _writeTable(
      String tableName, List<Map<String, Object?>> rows) async {
    await _store
        .record(tableName)
        .put(_db!, <String, Object?>{_rowsKey: rows});
    _hasData = true;
  }

  /// 返回某中文表的固定 schema 列集合（Tables.all 中对应表）。
  Set<String> _allowedKeys(String table) {
    for (final t in Tables.all) {
      if (t.name == table) {
        return t.keys.toSet();
      }
    }
    return const {};
  }

  /// 从 `DELETE FROM "表名" ...` / `UPDATE "表名" ...` 提取中文表名。
  String? _extractTableName(String sql) {
    final m = RegExp(
            r'^(?:DELETE\s+FROM|UPDATE)\s+"([^"]+)"', caseSensitive: false)
        .firstMatch(sql);
    return m?.group(1);
  }

  /// 从 WHERE 子句提取列名（支持 `col = ?` / `"col" = ?`）。
  String? _parseWhereColumn(String where) {
    final m = RegExp(r'"?\s*([A-Za-z][A-Za-z0-9_]*)\s*"?\s*=\s*\?')
        .firstMatch(where);
    return m?.group(1);
  }

  /// 从 SQL 的 WHERE 子句提取列名。
  String? _extractWhereColumn(String sql) {
    final m = RegExp(r'WHERE\s+"?\s*([A-Za-z][A-Za-z0-9_]*)\s*"?\s*=',
            caseSensitive: false)
        .firstMatch(sql);
    return m?.group(1);
  }

  /// 从 `UPDATE ... SET col = ?` 提取列名。
  String? _extractSetColumn(String sql) {
    final m = RegExp(r'SET\s+"?\s*([A-Za-z][A-Za-z0-9_]*)\s*"?\s*=',
            caseSensitive: false)
        .firstMatch(sql);
    return m?.group(1);
  }
}
