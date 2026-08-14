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

  /// 用新文件替换本地数据库并重开（同步流程调用，旧连接先关）。
  Future<void> replaceWith(File newDbFile) async {
    await close();
    final target = _dbPath ?? await _defaultPath();
    _dbPath = target;
    final file = File(target);
    if (file.existsSync()) {
      // 同步前先备份旧库，避免同步失败丢数据
      final bak = File('$target.bak');
      if (bak.existsSync()) bak.deleteSync();
      file.copySync(bak.path);
    }
    newDbFile.copySync(target);
    _db = await openDatabase(target, readOnly: false);
    _exists = true;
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
}
