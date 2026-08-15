/// AI 变更执行服务：解析并执行 AI 助手返回的 changes（对齐 PC 端 apply_one_normalized_change）。
///
/// 数据流（云端为真源 + 本地 SQLite 副本，与各业务录入服务一致）：
///   - add/update：先写云端 Supabase，再写本地副本；库存汇总表、关联表禁止直接改。
///   - delete：云端删除 + 本地删除，并尽量清理关联。
///   - add_knowledge / remove_knowledge：写入本地知识库（shared_preferences）。
///   - set_setting / import：移动端不支持，返回明确提示。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import 'supabase_client.dart';
import 'supabase_config.dart';
import 'sync_service.dart';

/// AI 变更执行结果：单条 change 是否成功 + 展示用描述。
class AgentChangeResult {
  final bool success;
  final String message;
  const AgentChangeResult({required this.success, required this.message});

  @override
  String toString() => message;
}

/// 单条 AI 变更（从 JSON 解析）。
class AgentChange {
  final String operation; // add | update | delete | add_knowledge | remove_knowledge | ...
  final String table; // 中文表名
  final String id;
  final Map<String, dynamic> fields;
  const AgentChange({
    required this.operation,
    required this.table,
    required this.id,
    required this.fields,
  });

  static AgentChange fromJson(Map<String, dynamic> json) {
    final fields = json['fields'];
    return AgentChange(
      operation: '${json['operation'] ?? ''}',
      table: '${json['table'] ?? ''}',
      id: '${json['id'] ?? ''}',
      fields: fields is Map<String, dynamic>
          ? fields
          : (fields is Map ? Map<String, dynamic>.from(fields) : {}),
    );
  }
}

/// ID 前缀（对齐桌面端 excel.rs get_sheet_prefix）。
const Map<String, String> kTableIdPrefix = {
  '螺丝规格表': 'LS',
  '冲头信息表': 'CT',
  '冲头入库记录': 'CG',
  '冲头领用记录': 'CL',
  '冲头-螺丝规格关联': 'GL',
  '牙板信息表': 'YB',
  '牙板入库记录': 'YG',
  '牙板领用记录': 'YL',
  '牙板-螺丝规格关联': 'YL',
  '皮带信息表': 'PD',
  '皮带入库记录': 'PG',
  '皮带使用记录': 'PS',
  '主模具信息表': 'ZM',
  '主模具入库记录': 'ZG',
  '主模具使用记录': 'ZS',
  '主模具-线材关联': 'ZL',
  '剪刀信息表': 'JD',
  '剪刀入库记录': 'JG',
  '剪刀使用记录': 'JS',
  '剪刀-线材关联': 'JL',
  '上冲信息表': 'SC',
  '上冲入库记录': 'SG',
  '上冲使用记录': 'SS',
  '上冲-线材关联': 'SL',
};

/// 云端 next_id 序列名（对齐桌面端 supabase.rs seq 名）。
const Map<String, String> kTableSeqName = {
  '螺丝规格表': 'screw_spec',
  '冲头信息表': 'punch',
  '冲头入库记录': 'punch_in',
  '冲头领用记录': 'punch_out',
  '冲头-螺丝规格关联': 'punch_screw_rel',
  '牙板信息表': 'die',
  '牙板入库记录': 'die_in',
  '牙板领用记录': 'die_out',
  '牙板-螺丝规格关联': 'die_screw_rel',
  '皮带信息表': 'belt',
  '皮带入库记录': 'belt_in',
  '皮带使用记录': 'belt_out',
  '主模具信息表': 'main_mold',
  '主模具入库记录': 'main_mold_in',
  '主模具使用记录': 'main_mold_out',
  '主模具-线材关联': 'main_mold_wire_rel',
  '剪刀信息表': 'scissor',
  '剪刀入库记录': 'scissor_in',
  '剪刀使用记录': 'scissor_out',
  '剪刀-线材关联': 'scissor_wire_rel',
  '上冲信息表': 'upper_punch',
  '上冲入库记录': 'upper_punch_in',
  '上冲使用记录': 'upper_punch_out',
  '上冲-线材关联': 'upper_punch_wire_rel',
};

/// 知识库存储 key（shared_preferences）。
const String kAgentKnowledgeKey = 'agent_knowledge_v1';

class AgentChangeExecutor {
  AgentChangeExecutor._();
  static final AgentChangeExecutor instance = AgentChangeExecutor._();

  SupabaseClient? _client;
  SupabaseClient get _supabase => _client ??= builtInSupabaseClient();

  /// 知识库：读取全部条目（注入 AI 上下文）。
  Future<List<String>> loadKnowledge() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(kAgentKnowledgeKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => '${e ?? ''}').where((s) => s.isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveKnowledge(List<String> entries) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(kAgentKnowledgeKey, jsonEncode(entries));
  }

  /// 执行 AI 返回的 changes；返回逐条结果描述。
  /// 任一失败不中断其余（尽量继续，但返回时汇总错误）。
  Future<List<AgentChangeResult>> execute(List<AgentChange> changes) async {
    final results = <AgentChangeResult>[];
    for (final c in changes) {
      try {
        results.add(await _executeOne(c));
      } catch (e) {
        results.add(AgentChangeResult(
            success: false, message: '变更失败（${c.operation} ${c.table}）：$e'));
      }
    }
    return results;
  }

  Future<AgentChangeResult> _executeOne(AgentChange c) async {
    final op = c.operation;
    // 知识库
    if (op == 'add_knowledge') {
      final entry = '${c.fields['entry'] ?? ''}'.trim();
      if (entry.isEmpty) {
        return const AgentChangeResult(
            success: false, message: '知识库条目为空，未添加');
      }
      final list = await loadKnowledge();
      if (!list.contains(entry)) {
        list.add(entry);
        if (list.length > 100) {
          list.removeRange(0, list.length - 100);
        }
        await _saveKnowledge(list);
      }
      return AgentChangeResult(success: true, message: '已添加知识库条目');
    }
    if (op == 'remove_knowledge') {
      final entry = '${c.fields['entry'] ?? ''}'.trim();
      final list = await loadKnowledge();
      final removed = list.remove(entry);
      await _saveKnowledge(list);
      return AgentChangeResult(
          success: removed,
          message: removed ? '已删除知识库条目' : '知识库中未找到该条目，未删除');
    }
    if (op == 'set_setting') {
      return const AgentChangeResult(
          success: false,
          message: '移动端暂不支持自动修改系统设置，请到「更多/设置」页手动调整');
    }
    if (op == 'import') {
      return const AgentChangeResult(
          success: false,
          message: '移动端暂不支持自动导入，请到对应业务页的导入功能操作');
    }

    // 业务数据 add / update / delete
    final table = c.table;
    TableDef? tableDef;
    for (final t in Tables.all) {
      if (t.name == table) {
        tableDef = t;
        break;
      }
    }
    if (tableDef == null) {
      return AgentChangeResult(success: false, message: '未知业务表「$table」');
    }
    if (tableDef.name.contains('库存汇总')) {
      return AgentChangeResult(
          success: false, message: '「$table」为只读计算表，禁止修改');
    }
    // 关联表（*-关联）默认允许 AI 建联/删联，但字段校验仍需按表定义。
    final fields = _filterFields(tableDef, c.fields);

    if (op == 'add') {
      final id = c.id.isNotEmpty
          ? c.id
          : await _nextId(tableDef);
      final row = <String, String>{'id': id};
      fields.forEach((k, v) => row[k] = _toText(v));
      await _supabase.upsertRow(table, row);
      await DbService.instance.insertRow(tableDef, row);
      SyncService.instance.bumpVersion();
      return AgentChangeResult(success: true, message: '已新增「$table」记录（$id）');
    }
    if (op == 'update') {
      if (c.id.isEmpty) {
        return AgentChangeResult(success: false, message: '更新「$table」缺少记录 id');
      }
      // 云端：upsert 只更新提供的列，保留其余（Supabase 按主键合并）。
      final cloudRow = <String, String>{'id': c.id};
      fields.forEach((k, v) => cloudRow[k] = _toText(v));
      await _supabase.upsertRow(table, cloudRow);

      // 本地：INSERT OR REPLACE 会整行覆盖，先合并现有记录，避免清空未提供的列。
      final existing = await DbService.instance.rowById(tableDef, c.id) ?? {};
      final localRow = <String, String>{'id': c.id};
      existing.forEach((k, v) {
        localRow[k] = v == null ? '' : v.toString();
      });
      fields.forEach((k, v) => localRow[k] = _toText(v));
      await DbService.instance.insertRow(tableDef, localRow);

      SyncService.instance.bumpVersion();
      return AgentChangeResult(
          success: true, message: '已更新「$table」记录（${c.id}）');
    }
    if (op == 'delete') {
      if (c.id.isEmpty) {
        return AgentChangeResult(success: false, message: '删除「$table」缺少记录 id');
      }
      await _supabase.deleteRow(table, c.id);
      await DbService.instance.deleteRow(tableDef, c.id);
      await _cleanupLinked(table, c.id);
      SyncService.instance.bumpVersion();
      return AgentChangeResult(
          success: true, message: '已删除「$table」记录（${c.id}）');
    }
    return AgentChangeResult(
        success: false, message: '不支持的变更操作「$op」');
  }

  /// 生成新 ID：云端 next_id 优先，失败回退本地序号。
  Future<String> _nextId(TableDef table) async {
    final prefix = kTableIdPrefix[table.name] ?? 'ID';
    final seqName = kTableSeqName[table.name] ?? table.name;
    final cloud = await _supabase.nextId(seqName, prefix);
    if (cloud != null && cloud.isNotEmpty) return cloud;
    final rows = await DbService.instance.rowsOf(table);
    return DbService.instance.generateSeqId(prefix, rows);
  }

  /// 只保留表定义内允许的字段（避免注入未知列）。
  Map<String, dynamic> _filterFields(
      TableDef table, Map<String, dynamic> fields) {
    final allowed = table.keys.toSet();
    final out = <String, dynamic>{};
    fields.forEach((k, v) {
      if (allowed.contains(k)) out[k] = v;
    });
    return out;
  }

  String _toText(dynamic v) {
    if (v == null) return '';
    if (v is String) return v;
    if (v is num) return v.toString();
    if (v is bool) return v.toString();
    return v.toString();
  }

  /// 删除主记录后清理关联表（云端 + 本地）。
  Future<void> _cleanupLinked(String table, String id) async {
    final maps = <String, (String, String)>{
      '螺丝规格表': ('冲头-螺丝规格关联', 'screwSpecId'),
      '冲头信息表': ('冲头-螺丝规格关联', 'punchId'),
      '牙板信息表': ('牙板-螺丝规格关联', 'dieId'),
      '皮带信息表': ('皮带使用记录', 'beltId'),
      '主模具信息表': ('主模具使用记录', 'mainMoldId'),
      '剪刀信息表': ('剪刀使用记录', 'scissorId'),
      '上冲信息表': ('上冲使用记录', 'upperPunchId'),
    };
    final link = maps[table];
    if (link == null) return;
    final (relName, col) = link;
    try {
      await _supabase.deleteWhere(relName, col, id);
    } catch (_) {}
    try {
      await DbService.instance
          .rawDelete('DELETE FROM "$relName" WHERE "$col" = ?', [id]);
    } catch (_) {}
  }
}
