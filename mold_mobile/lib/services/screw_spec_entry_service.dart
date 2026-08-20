/// 螺丝规格录入服务：新增/编辑/删除螺丝规格主记录。
///
/// 数据流（云端为真源）：
///   1) 生成唯一 ID（优先云端 next_id RPC，失败回退本地序号，前缀 LS）。
///   2) 重复检测（对齐 PC 端：规则 A 名称+头型+牙型、规则 B 外部ID+客户；
///      仅提示不阻止，用户可强制保存）。
///   3) 先写云端 Supabase，成功后再写本地 SQLite 副本，并差异同步
///      冲头/牙板关联表（对齐 PC 端 syncLinks）。
library;

import '../core/constants.dart';
import '../data/db_service.dart';
import '../utils/die_normalize.dart';
import 'operation_log_service.dart';
import 'supabase_client.dart';
import 'supabase_config.dart';
import 'sync_service.dart';

/// 螺丝规格主表 ID 前缀（对齐桌面端 get_sheet_prefix）。
const String kScrewSpecPrefix = 'LS';

class ScrewSpecEntryService {
  ScrewSpecEntryService._();
  static final ScrewSpecEntryService instance = ScrewSpecEntryService._();

  SupabaseClient? _client;
  SupabaseClient get _supabase => _client ??= builtInSupabaseClient();

  /// 生成螺丝规格新 ID。
  Future<String> nextId() async {
    final cloud = await _supabase.nextId('screw_spec', kScrewSpecPrefix);
    if (cloud != null) return cloud;
    final rows = await DbService.instance.rowsOf(Tables.screwSpec);
    return DbService.instance.generateSeqId(kScrewSpecPrefix, rows);
  }

  /// 新增/编辑螺丝规格主记录。
  /// [existingId] 为空表示新增；否则为编辑。
  /// [punchNames]/[dieNames] 为选中的冲头/牙板名称列表（不含「无」）。
  Future<Map<String, Object?>> saveScrewSpec(
    Map<String, String> form, {
    String? existingId,
    List<String> punchNames = const [],
    List<String> dieNames = const [],
  }) async {
    final isEdit = existingId != null && existingId.isNotEmpty;
    final id = isEdit ? existingId : await nextId();
    final row = <String, Object?>{'id': id, ...form};

    // 先写云端主表（新增用纯 INSERT，同 id 冲突抛错不覆盖；编辑按主键覆盖）
    await _supabase.upsertRow(Tables.screwSpec.name, {...form, 'id': id},
        insert: !isEdit);
    // 再写本地副本（新增先查重，本地已存在同 id 则抛错）
    await DbService.instance
        .insertRow(Tables.screwSpec, row, strict: !isEdit);

    // 差异同步冲头/牙板关联表（云端 + 本地）
    await _syncPunchLinks(id, punchNames);
    await _syncDieLinks(id, dieNames);

    _bump();
    _logOperation(
      Tables.screwSpec.name,
      isEdit ? 'update' : 'add',
      id,
      '${isEdit ? '修改' : '新增'}螺丝规格：${form['name'] ?? id}',
    );
    return row;
  }

  /// 删除螺丝规格主记录（云端 + 本地），并清理关联表。
  Future<void> deleteScrewSpec(String id) async {
    await _supabase.deleteRow(Tables.screwSpec.name, id);
    await DbService.instance.deleteRow(Tables.screwSpec, id);
    // 云端清理关联
    try {
      await _supabase.deleteWhere(Tables.punchRel.name, 'screwSpecId', id);
    } catch (_) {}
    try {
      await _supabase.deleteWhere(Tables.dieRel.name, 'screwSpecId', id);
    } catch (_) {}
    // 本地清理关联
    try {
      await DbService.instance.rawDelete(
          'DELETE FROM "冲头-螺丝规格关联" WHERE screwSpecId = ?', [id]);
    } catch (_) {}
    try {
      await DbService.instance.rawDelete(
          'DELETE FROM "牙板-螺丝规格关联" WHERE screwSpecId = ?', [id]);
    } catch (_) {}
    _bump();
    _logOperation(Tables.screwSpec.name, 'delete', id, '删除螺丝规格：$id');
  }

  /// 差异同步冲头关联：只删除已取消、只新增缺少（对齐 PC 端 syncLinks）。
  Future<void> _syncPunchLinks(String screwSpecId, List<String> names) async {
    final targetIds = await _findPunchIdsByNames(names);
    await _syncLinks(
      relTable: Tables.punchRel,
      itemIdKey: 'punchId',
      screwSpecId: screwSpecId,
      targetIds: targetIds,
    );
  }

  /// 差异同步牙板关联。
  Future<void> _syncDieLinks(String screwSpecId, List<String> names) async {
    final targetIds = await _findDieIdsByNames(names);
    await _syncLinks(
      relTable: Tables.dieRel,
      itemIdKey: 'dieId',
      screwSpecId: screwSpecId,
      targetIds: targetIds,
    );
  }

  /// 用「名称+规格+材质」唯一匹配冲头（对齐螺丝表单冲头选择器 valueOf）：
  /// 同名但规格/材质不同的冲头是不同记录，仅按名称匹配会把它们全部关联。
  /// 用「名称+规格」匹配冲头（材质不作为唯一标识，材质不同视为同一冲头，
  /// 仅用于显示库存）：同名同规格的冲头（不同材质）应全部关联。
  Future<List<String>> _findPunchIdsByNames(List<String> names) async {
    final punches = await DbService.instance.rowsOf(Tables.punchInfo);
    final ids = <String>[];
    final seen = <String>{};
    for (final n in names) {
      for (final p in punches) {
        final pid = '${p['id'] ?? ''}';
        final pname = '${p['name'] ?? ''}';
        final pspec = '${p['spec'] ?? ''}';
        // 候选冲头的「名称 规格」组合（不含材质）
        final display = <String>[
          pname.trim(),
          pspec.trim(),
        ].where((s) => s.isNotEmpty).join(' ');
        if (!seen.contains(pid) && _punchDisplayEqual(n, display)) {
          ids.add(pid);
          seen.add(pid);
        }
      }
    }
    return ids;
  }

  /// 判断用户输入的冲头显示值与候选是否相等（只比较「名称+规格」：
  /// 名称按 normalizePunchName 归一，规格按 normalizeText 归一，忽略材质）。
  bool _punchDisplayEqual(String a, String b) {
    final pa = a.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    final pb = b.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    if (pa.isEmpty || pb.isEmpty) return false;
    if (normalizePunchName(pa.first) != normalizePunchName(pb.first)) return false;
    if (pa.length != pb.length) return false;
    for (var i = 1; i < pa.length; i++) {
      if (normalizeText(pa[i]) != normalizeText(pb[i])) return false;
    }
    return true;
  }

  Future<List<String>> _findDieIdsByNames(List<String> names) async {
    final dies = await DbService.instance.rowsOf(Tables.dieInfo);
    final ids = <String>[];
    final seen = <String>{};
    for (final n in names) {
      for (final d in dies) {
        final display = dieDisplayValue(d);
        final did = '${d['id'] ?? ''}';
        if ((display == n || '${d['name'] ?? ''}' == n) &&
            !seen.contains(did)) {
          ids.add(did);
          seen.add(did);
        }
      }
    }
    return ids;
  }

  /// 关联表差异同步（云端 + 本地）：目标集合 = 已有关联 ∪ 新增，删掉多余。
  Future<void> _syncLinks({
    required TableDef relTable,
    required String itemIdKey,
    required String screwSpecId,
    required List<String> targetIds,
  }) async {
    final existing = await DbService.instance.queryWhere(
      relTable,
      where: 'screwSpecId = ?',
      whereArgs: [screwSpecId],
    );
    final existingByItem = <String, Map<String, Object?>>{};
    for (final e in existing) {
      final itemId = '${e[itemIdKey] ?? ''}';
      if (itemId.isNotEmpty && !existingByItem.containsKey(itemId)) {
        existingByItem[itemId] = e;
      }
    }
    final targetSet = targetIds.toSet();

    // 删除已取消的关联
    for (final entry in existingByItem.entries) {
      if (!targetSet.contains(entry.key)) {
        final relId = '${entry.value['id'] ?? ''}';
        try {
          await _supabase.deleteRow(relTable.name, relId);
        } catch (_) {}
        try {
          await DbService.instance.deleteRow(relTable, relId);
        } catch (_) {}
      }
    }

    // 新增缺少的关联
    for (final itemId in targetIds) {
      if (existingByItem.containsKey(itemId)) continue;
      final relId =
          await _nextRelId(relTable);
      final rel = <String, String>{
        'id': relId,
        itemIdKey: itemId,
        'screwSpecId': screwSpecId,
      };
      try {
        await _supabase.upsertRow(relTable.name, rel, insert: true);
      } catch (_) {}
      try {
        await DbService.instance.insertRow(relTable, rel, strict: true);
      } catch (_) {}
    }
  }

  Future<String> _nextRelId(TableDef relTable) async {
    final prefix = relTable.name == '冲头-螺丝规格关联' ? 'GL' : 'YL';
    final seqName =
        relTable.name == '冲头-螺丝规格关联' ? 'punch_screw_rel' : 'die_screw_rel';
    final cloud = await _supabase.nextId(seqName, prefix);
    if (cloud != null) return cloud;
    final rows = await DbService.instance.rowsOf(relTable);
    return DbService.instance.generateSeqId(prefix, rows);
  }

  /// 牙板显示值（名称 机型 线径），对齐 PC 端 dieDisplayValue。
  String dieDisplayValue(Map<String, Object?> d) {
    return [
      '${d['name'] ?? ''}'.trim(),
      '${d['machineType'] ?? ''}'.trim(),
      '${d['wireDiameter'] ?? ''}'.trim(),
    ].where((s) => s.isNotEmpty).join(' ');
  }

  void _bump() => SyncService.instance.bumpVersion();

  /// 记录操作日志（尽力而为，异步不阻塞）。
  void _logOperation(String tableName, String operation, String recordId, String summary) {
    OperationLogService.instance.log(tableName, operation, recordId, summary);
  }
}

/// 螺丝规格重复检测结果（对齐 PC 端 duplicateReason）。
class ScrewSpecDuplicate {
  final List<String> reasons;
  final bool hasDuplicate;
  ScrewSpecDuplicate(this.reasons) : hasDuplicate = reasons.isNotEmpty;
}

/// 重复检测：仅提示不阻止（用户可强制保存）。
ScrewSpecDuplicate detectScrewSpecDuplicate(
  Map<String, Object?> candidate,
  List<Map<String, Object?>> rows, {
  String excludeId = '',
}) {
  String key(String v) => normalizeText(v);
  final lines = <String>[];
  final customerA = key('${candidate['customer'] ?? ''}');
  final extA = key('${candidate['externalId'] ?? ''}');
  final nameA = key('${candidate['name'] ?? ''}');
  final headA = key('${candidate['headType'] ?? ''}');
  final threadA = key('${candidate['threadType'] ?? ''}');

  for (final b in rows) {
    if ('${b['id'] ?? ''}' == excludeId) continue;
    final customerB = key('${b['customer'] ?? ''}');
    if (customerA != customerB) continue; // 客户不一致 → 独立规格

    final extB = key('${b['externalId'] ?? ''}');
    if (extA.isNotEmpty && extB.isNotEmpty && extA != extB) continue;

    final nameB = key('${b['name'] ?? ''}');
    final headB = key('${b['headType'] ?? ''}');
    final threadB = key('${b['threadType'] ?? ''}');
    if ((nameA.isNotEmpty || headA.isNotEmpty || threadA.isNotEmpty) &&
        nameA == nameB &&
        headA == headB &&
        threadA == threadB) {
      lines.add('名称、头型、牙型相同：${b['name'] ?? '-'} / '
          '${b['headType'] ?? '-'} / ${b['threadType'] ?? '-'}'
          '（客户：${b['customer'] ?? '-'}'
          '${extA.isNotEmpty && extB.isNotEmpty ? '，外部ID：${b['externalId']}' : ''}）');
      continue;
    }

    if (extA.isNotEmpty &&
        extB.isNotEmpty &&
        customerA.isNotEmpty &&
        customerB.isNotEmpty &&
        extA == extB) {
      lines.add('外部ID、客户相同：${b['externalId']} / ${b['customer']}');
    }
  }
  return ScrewSpecDuplicate(lines);
}
