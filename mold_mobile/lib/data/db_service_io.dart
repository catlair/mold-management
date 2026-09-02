/// SQLite 数据层（io 平台：Android/iOS/桌面）。
/// 直接打开从 WebDAV 下载的桌面版 mold-data.db。
/// 不重建表、不迁移——schema 由桌面端维护，移动端只读浏览。
/// 与 Web 端（db_service_web.dart）通过 db_service.dart 条件导出共享同一
/// DbService 接口，业务调用方零改动。
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../core/constants.dart';

class DbService {
  DbService._();
  static final DbService instance = DbService._();

  Database? _db;
  String? _dbPath;
  bool _exists = false;

  /// 当前使用的数据库文件路径（应用文档目录下 mold-data.db）。
  String? get dbPath => _dbPath;
  bool get hasDatabase => _dbPath != null && _exists;
  bool get isOpen => _db != null;

  Future<String> _defaultPath() async {
    final dir = await getApplicationDocumentsDirectory();
    return p.join(dir.path, 'mold-data.db');
  }

  /// 打开（或新建）数据库。若文件不存在则返回 false（尚未同步）。
  Future<bool> open({String? path}) async {
    if (_db != null) return true;
    final target = path ?? await _defaultPath();
    _dbPath = target;
    if (!File(target).existsSync()) {
      _exists = false;
      return false;
    }
    _db = await openDatabase(target, readOnly: false);
    _exists = true;
    // 打开后立即确保表结构（含 id 主键迁移），保证编辑/录入的 INSERT OR REPLACE 生效。
    try {
      await _ensureAllTables(_db!);
    } catch (e) {
      // 迁移失败不阻断打开（数据仍可读；编辑重复问题会在下次成功迁移后解决）
      // ignore: avoid_print
      print('[DbService] 建表/迁移失败: $e');
    }
    return true;
  }

  /// 同步前确保本地库已打开（首次同步时数据库文件尚不存在，需创建空库后打开，
  /// 后续 importSupabaseData 会按固定 schema 建表）。Web 端直接 open() 即可。
  Future<bool> openForSync() async {
    if (_db != null) return true;
    final opened = await open();
    if (!opened) {
      final target = await _defaultPath();
      File(target).createSync(recursive: true);
      return open(path: target);
    }
    return true;
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
    _exists = false;
  }

  Future<List<Map<String, Object?>>> queryAll(TableDef table) async {
    final db = _require();
    // 表名为中文，显式加引号避免解析歧义
    return db.rawQuery('SELECT * FROM "${table.name}"');
  }

  Future<List<Map<String, Object?>>> queryWhere(
    TableDef table, {
    String? where,
    List<Object?>? whereArgs,
    int? limit,
  }) async {
    final db = _require();
    final sql = 'SELECT * FROM "${table.name}"'
        '${where == null ? '' : ' WHERE $where'}'
        '${limit == null ? '' : ' LIMIT $limit'}';
    return db.rawQuery(sql, whereArgs);
  }

  Future<int> count(TableDef table) async {
    final db = _require();
    final result = await db.rawQuery('SELECT COUNT(*) AS c FROM "${table.name}"');
    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// 各主信息表行数（首页概览）。
  Future<Map<String, int>> overviewCounts() async {
    final db = _require();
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
      final result =
          await db.rawQuery('SELECT COUNT(*) AS c FROM "${t.name}"');
      out[t.name] = Sqflite.firstIntValue(result) ?? 0;
    }
    return out;
  }

  /// 螺丝关联的冲头列表（通过 冲头-螺丝规格关联 表 JOIN 冲头信息表，
  /// 并 LEFT JOIN 冲头库存汇总 取当前库存与状态，对齐桌面端）。
  Future<List<Map<String, Object?>>> screwPunches(String screwId) async {
    final db = _require();
    return db.rawQuery(
      'SELECT p.*, s.currentStock AS currentStock, s.status AS stockStatus '
      'FROM "冲头-螺丝规格关联" r '
      'JOIN "冲头信息表" p ON p.id = r.punchId '
      'LEFT JOIN "冲头库存汇总" s ON s.punchId = p.id '
      'WHERE r.screwSpecId = ?',
      [screwId],
    );
  }

  /// 螺丝关联的牙板列表（通过 牙板-螺丝规格关联 表 JOIN 牙板信息表，
  /// 并 LEFT JOIN 牙板库存汇总 取当前库存与状态，对齐桌面端）。
  Future<List<Map<String, Object?>>> screwDies(String screwId) async {
    final db = _require();
    return db.rawQuery(
      'SELECT p.*, s.currentStock AS currentStock, s.status AS stockStatus '
      'FROM "牙板-螺丝规格关联" r '
      'JOIN "牙板信息表" p ON p.id = r.dieId '
      'LEFT JOIN "牙板库存汇总" s ON s.dieId = p.id '
      'WHERE r.screwSpecId = ?',
      [screwId],
    );
  }

  /// 指定冲头关联的螺丝规格列表（反向关联，冲头 → 螺丝）。
  Future<List<Map<String, Object?>>> punchesScrews(String punchId) async {
    final db = _require();
    return db.rawQuery(
      'SELECT s.* FROM "冲头-螺丝规格关联" r '
      'JOIN "螺丝规格表" s ON s.id = r.screwSpecId '
      'WHERE r.punchId = ? '
      'ORDER BY s.id',
      [punchId],
    );
  }

  /// 指定牙板关联的螺丝规格列表（反向关联，牙板 → 螺丝）。
  Future<List<Map<String, Object?>>> diesScrews(String dieId) async {
    final db = _require();
    return db.rawQuery(
      'SELECT s.* FROM "牙板-螺丝规格关联" r '
      'JOIN "螺丝规格表" s ON s.id = r.screwSpecId '
      'WHERE r.dieId = ? '
      'ORDER BY s.id',
      [dieId],
    );
  }

  /// 冲头信息 + 当前库存/状态（JOIN 冲头库存汇总）。
  Future<List<Map<String, Object?>>> punchWithStock() async {
    final db = _require();
    return db.rawQuery(
      'SELECT p.*, s.currentStock AS currentStock, s.status AS stockStatus '
      'FROM "冲头信息表" p '
      'LEFT JOIN "冲头库存汇总" s ON s.punchId = p.id '
      'ORDER BY p.id',
    );
  }

  /// 牙板信息 + 当前库存/状态（JOIN 牙板库存汇总）。
  Future<List<Map<String, Object?>>> dieWithStock() async {
    final db = _require();
    return db.rawQuery(
      'SELECT p.*, s.currentStock AS currentStock, s.status AS stockStatus '
      'FROM "牙板信息表" p '
      'LEFT JOIN "牙板库存汇总" s ON s.dieId = p.id '
      'ORDER BY p.id',
    );
  }

  /// 读取指定中文表全部行（供 ID 生成与重复检测）。
  Future<List<Map<String, Object?>>> rowsOf(TableDef table) =>
      queryAll(table);

  /// 查询某表的单行（按 id）。
  Future<Map<String, Object?>?> rowById(TableDef table, String id) async {
    final db = _require();
    final rows = await db.rawQuery(
      'SELECT * FROM "${table.name}" WHERE id = ? LIMIT 1',
      [id],
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// 插入一行。仅写入表定义内的列。
  /// [strict] 为 true 时（新增场景）：若本地已存在相同 id 则抛异常，
  /// 不覆盖旧数据（编辑场景传 false，保持 INSERT OR REPLACE 覆盖）。
  Future<void> insertRow(TableDef table, Map<String, Object?> row,
      {bool strict = false}) async {
    final db = _require();
    final allowed = table.keys;
    final filtered = row.entries.where((e) => allowed.contains(e.key)).toList();
    if (filtered.isEmpty) return;
    if (strict) {
      final id = '${row['id'] ?? ''}';
      if (id.isNotEmpty) {
        final existing = await rowById(table, id);
        if (existing != null) {
          throw StateError('本地已存在相同 ID：$id，请刷新后重试');
        }
      }
    }
    final cols = filtered.map((e) => '"${e.key}"').join(', ');
    final placeholders = filtered.map((_) => '?').join(', ');
    await db.rawInsert(
      'INSERT OR REPLACE INTO "${table.name}" ($cols) VALUES ($placeholders)',
      filtered.map((e) => e.value).toList(),
    );
  }

  /// 删除表中指定 id 的行。
  Future<void> deleteRow(TableDef table, String id) async {
    final db = _require();
    await db.rawDelete('DELETE FROM "${table.name}" WHERE id = ?', [id]);
  }

  /// 批量按 id 覆盖插入（增量同步 upsert 语义）：与 [insertRow] 同列过滤，
  /// 忽略 updated_at 等云端同步字段。整体在单个事务内提交。
  Future<void> upsertRows(
      String tableName, List<Map<String, String>> rows) async {
    final db = _require();
    final allowed = _allowedKeys(tableName);
    final quotedTable = '"$tableName"';
    await db.transaction((txn) async {
      for (final row in rows) {
        if (row.isEmpty) continue;
        final filtered =
            row.entries.where((e) => allowed.contains(e.key)).toList();
        if (filtered.isEmpty) continue;
        final cols = filtered.map((e) => '"${e.key}"').join(', ');
        final placeholders = filtered.map((_) => '?').join(', ');
        await txn.rawInsert(
          'INSERT OR REPLACE INTO $quotedTable ($cols) VALUES ($placeholders)',
          filtered.map((e) => e.value).toList(),
        );
      }
    });
  }

  /// 执行一条 DELETE 语句（用于清理库存汇总等场景）。
  Future<int> rawDelete(String sql, [List<Object?>? args]) async {
    final db = _require();
    return db.rawDelete(sql, args);
  }

  /// 删除对账：删除表中不在 cloudIds 内的行（云端为真源）。返回删除行数。
  /// 增量同步的删除传播此前缺失，云端已删的行会在本地永久保留。
  Future<int> pruneAbsentIds(String tableName, Set<String> cloudIds) async {
    final db = _require();
    final rows = await db.rawQuery('SELECT id FROM "$tableName"');
    final missing = rows
        .map((r) => '${r['id'] ?? ''}')
        .where((id) => id.isNotEmpty && !cloudIds.contains(id))
        .toList();
    await db.transaction((txn) async {
      for (final id in missing) {
        await txn.rawDelete('DELETE FROM "$tableName" WHERE id = ?', [id]);
      }
    });
    return missing.length;
  }

  /// 执行一条 UPDATE 语句（用于同步库存汇总名称等场景）。
  Future<int> rawUpdate(String sql, [List<Object?>? args]) async {
    final db = _require();
    return db.rawUpdate(sql, args);
  }

  /// 重算指定牙板的库存汇总并写回本地「牙板库存汇总」表。
  /// currentStock = 已到货入库数量之和 - 领用数量之和（对齐桌面端 calculate_stock）。
  /// [infoName] 牙板名称；[safetyStock] 安全库存。返回最新 stock 行。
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
    final db = _require();
    // 已到货入库合计
    final inRows = await db.rawQuery(
      'SELECT quantity FROM "${inTable.name}" WHERE "$itemIdKey" = ? AND status = ?',
      [itemId, '已到货'],
    );
    var totalIn = 0;
    for (final r in inRows) {
      final q = int.tryParse('${r['quantity'] ?? ''}');
      if (q != null) totalIn += q;
    }
    // 领用/使用合计
    final outRows = await db.rawQuery(
      'SELECT quantity FROM "${outTable.name}" WHERE "$itemIdKey" = ?',
      [itemId],
    );
    var totalOut = 0;
    for (final r in outRows) {
      final q = int.tryParse('${r['quantity'] ?? ''}');
      if (q != null) totalOut += q;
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

  /// 同步/覆盖前备份本地数据库文件（保留最近 [keep] 份）。
  /// 双保险策略：云端拉取整表替换前先把当前本地库复制到 backups 目录，
  /// 云端数据被误操作/损坏时仍可从本地备份恢复。
  /// 返回备份文件路径；数据库文件不存在或备份失败返回 null。
  Future<String?> backupLocalDb({int keep = 10}) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final dbFile = File(p.join(dir.path, 'mold-data.db'));
      if (!dbFile.existsSync()) return null;
      final backupDir = Directory(p.join(dir.path, 'backups'));
      if (!backupDir.existsSync()) await backupDir.create(recursive: true);
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      final target = p.join(backupDir.path, 'mold-data-$stamp.db');
      // 关闭写事务的瞬时状态复制：直接文件复制（当前无并发写时足够）。
      await dbFile.copy(target);
      // 清理旧备份，只保留最近 keep 份。
      final files = backupDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.db'))
          .toList()
        ..sort((a, b) => b.path.compareTo(a.path));
      for (final f in files.skip(keep)) {
        try {
          await f.delete();
        } catch (_) {}
      }
      return target;
    } catch (_) {
      return null;
    }
  }

  /// 生成序号型 ID：前缀 + 4 位序号（如 YB0001）。
  /// 序号 = 表内「前缀 + 1~4 位数字」最大值 + 1（对齐桌面端 generate_id）。
  /// [rows] 为当前表全部行；无则传空。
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

  Database _require() {
    final db = _db;
    if (db == null) {
      throw StateError('数据库未打开，请先同步或确认本地数据库存在');
    }
    return db;
  }

  /// 从 Supabase 拉取的数据整表替换写入本地 SQLite。
  /// [data] 为 中文表名 -> 行列表（camelCase 列，与桌面版 schema 一致）。
  /// 表结构统一采用与桌面端 SHEETS 完全一致的固定 schema（Tables.all），
  /// 先完整建表再整表替换，保证移动端 db 与桌面端结构一致、文件互通。
  Future<Map<String, int>> importSupabaseData(
    Map<String, List<Map<String, String>>> data,
  ) async {
    final db = _require();
    final counts = <String, int>{};
    // 1) 用与桌面端一致的固定 schema 确保所有表存在（含完整列）。
    await _ensureAllTables(db);
    // 2) 整表替换数据。
    for (final entry in data.entries) {
      final table = entry.key;
      final rows = entry.value;
      final quotedTable = '"$table"';
      // 本地表固定 schema 允许的列（不含 updated_at 等云端同步字段）。
      final allowed = _allowedKeys(table);
      await db.rawDelete('DELETE FROM $quotedTable');
      for (final row in rows) {
        if (row.isEmpty) continue;
        // 仅插入本地表存在的列，跳过 updated_at 等额外字段。
        final filtered = row.entries
            .where((e) => allowed.contains(e.key))
            .toList();
        if (filtered.isEmpty) continue;
        final cols = filtered.map((e) => '"${e.key}"').join(', ');
        final placeholders = filtered.map((_) => '?').join(', ');
        await db.rawInsert(
          'INSERT INTO $quotedTable ($cols) VALUES ($placeholders)',
          filtered.map((e) => e.value).toList(),
        );
      }
      counts[table] = rows.length;
    }
    return counts;
  }

  /// 返回某中文表的固定 schema 列集合（Tables.all 中对应表）。
  Set<String> _allowedKeys(String table) {
    for (final t in Tables.all) {
      if (t.name == table) {
        return t.keys.toSet();
      }
    }
    // 表不在固定 schema 中：按其全部键允许（兼容旧库）。
    return const {};
  }

  /// 用 Tables.all 的固定 schema 创建所有业务表（与桌面端 SHEETS 完全一致）。
  /// id 列设为 PRIMARY KEY：保证本地 INSERT OR REPLACE 能按 id 覆盖（编辑/同步不产生重复行）。
  /// 对已存在的旧表（无主键，来自桌面端 mold-data.db 或旧版本建表）做迁移：重建加主键并保留数据。
  Future<void> _ensureAllTables(Database db) async {
    for (final t in Tables.all) {
      final cols = t.keys
          .map((k) => '"$k" TEXT${k == 'id' ? ' PRIMARY KEY' : ''}')
          .join(', ');
      await db.execute('CREATE TABLE IF NOT EXISTS "${t.name}" ($cols)');
      await _migrateTablePrimaryKey(db, t);
    }
  }

  /// 检查表 id 列是否为主键；不是则重建（加主键）并复制数据。
  Future<void> _migrateTablePrimaryKey(Database db, TableDef t) async {
    final tableName = t.name;
    final quoted = '"$tableName"';
    // 查看表结构：id 列是否已有主键标记
    final info = await db.rawQuery('PRAGMA table_info($quoted)');
    bool idIsPk = false;
    final existingCols = <String>{};
    for (final row in info) {
      final name = '${row['name'] ?? ''}';
      existingCols.add(name);
      if (name == 'id' && (row['pk'] is int && (row['pk'] as int) > 0)) {
        idIsPk = true;
      }
    }
    if (idIsPk) return;
    if (!existingCols.contains('id')) return;

    // 重建：新表（带主键）-> 复制数据 -> 删旧表 -> 重命名。
    // 仅复制 Tables.all 定义的列（与 importSupabaseData 保持一致）。
    final cols = t.keys.map((k) => '"$k" TEXT${k == 'id' ? ' PRIMARY KEY' : ''}');
    final tmpName = '"${tableName}_migrate_tmp"';
    await db.execute('DROP TABLE IF EXISTS $tmpName');
    await db.execute('CREATE TABLE $tmpName (${cols.join(', ')})');
    // 复制列：只复制新表也存在的列，避免缺列导致失败。
    // 用 INSERT OR REPLACE：同 id 重复行保留最后插入的一行（无主键旧表中 rowid 靠后即编辑后的新内容）。
    final copyCols = t.keys.where(existingCols.contains).toList();
    if (copyCols.isNotEmpty) {
      final copyColList = copyCols.map((c) => '"$c"').join(', ');
      await db.execute(
          'INSERT OR REPLACE INTO $tmpName ($copyColList) SELECT $copyColList FROM $quoted');
    }
    await db.execute('DROP TABLE $quoted');
    await db.execute('ALTER TABLE $tmpName RENAME TO $quoted');
    // 清理因无主键产生的重复行风险已消除（新表主键约束由 INSERT OR REPLACE 处理）。
  }
}
