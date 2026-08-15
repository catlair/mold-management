/// 统一搜索过滤工具：多字段模糊搜索 + 归一化（小写、乘号统一为 x，
/// 对齐 PC 端 DataTable.normalizeStr）。
library;

import 'die_normalize.dart';

/// 归一化搜索关键词与字段值。
String nkw(String v) => normalizeSearch(v);

/// 判断一行数据是否匹配搜索关键词（多字段任意匹配）。
/// [fields] 指定参与搜索的字段名；null 表示搜索全部字段。
/// 归一化后包含匹配，兼容大小写与乘号变体（×/*/x/X）。
bool rowMatches(
  Map<String, Object?> row,
  String keyword, {
  List<String>? fields,
}) {
  final k = nkw(keyword);
  if (k.isEmpty) return true;
  for (final entry in row.entries) {
    if (fields != null && !fields.contains(entry.key)) continue;
    final v = entry.value;
    if (v == null) continue;
    // 数组（如 punch/die 多值）扁平化为字符串再匹配
    final str = v is List ? v.join(', ') : '$v';
    if (nkw(str).contains(k)) return true;
  }
  return false;
}
