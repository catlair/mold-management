/// 预选项收集：从本地业务表收集某字段的去重非空值（对齐 PC 端预选项体验）。
library;

import '../core/constants.dart';
import '../data/db_service.dart';

/// 收集指定表某字段的去重非空值，去空、去重复，保持出现顺序。
Future<List<String>> collectFieldOptions(
  TableDef table,
  String field, {
  List<String> defaults = const [],
}) async {
  final rows = await DbService.instance.rowsOf(table);
  final seen = <String>{};
  final out = <String>[];
  void add(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty || seen.contains(s)) return;
    seen.add(s);
    out.add(s);
  }

  for (final d in defaults) {
    add(d);
  }
  for (final r in rows) {
    add('${r[field] ?? ''}');
  }
  return out;
}
