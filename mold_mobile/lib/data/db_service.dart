/// SQLite 数据层：直接打开从 WebDAV 下载的桌面版 mold-data.db。
/// 不重建表、不迁移——schema 由桌面端维护，移动端只读浏览。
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
  Future<void> _ensureAllTables(Database db) async {
    for (final t in Tables.all) {
      final cols = t.keys.map((k) => '"$k" TEXT').join(', ');
      await db.execute('CREATE TABLE IF NOT EXISTS "${t.name}" ($cols)');
    }
  }
}
