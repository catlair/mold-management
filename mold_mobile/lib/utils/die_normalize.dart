/// 牙板数据规范化与重复检测（对齐桌面端 Rust excel.rs / 前端 duplicateDetection.ts）。
library;

/// 全角转半角 + 常见符号归一 + 去空白 + 转小写（对齐桌面端 normalize_text）。
String normalizeText(String? value) {
  final chars = <String>[];
  for (final ch in (value ?? '').split('')) {
    if (ch == '\u3000') {
      chars.add(' ');
    } else if (ch == '、') {
      chars.add(',');
    } else {
      final code = ch.codeUnitAt(0);
      if (code >= 0xFF01 && code <= 0xFF5E) {
        chars.add(String.fromCharCode(code - 0xFEE0));
      } else {
        chars.add(ch);
      }
    }
  }
  return chars.join().toLowerCase().replaceAll(RegExp(r'\s+'), '');
}

/// 尺寸归一（对齐桌面端 normalize_dimension）：×/＊/* -> x，φ 去除，去掉毫米/mm 后缀，
/// 纯数字字符串统一为数值形式。
String normalizeDimension(String? value) {
  var normalized = normalizeText(value)
      .replaceAll('×', 'x')
      .replaceAll('＊', 'x')
      .replaceAll('*', 'x')
      .replaceAll('φ', '');

  for (final suffix in ['毫米', 'mm']) {
    if (normalized.endsWith(suffix)) {
      normalized = normalized.substring(0, normalized.length - suffix.length);
      break;
    }
  }

  if (RegExp(r'^[+-]?\d+(?:\.\d+)?$').hasMatch(normalized)) {
    final number = double.tryParse(normalized);
    if (number != null && number.isFinite) {
      if (number == number.truncateToDouble()) {
        return number.toInt().toString();
      }
      return number.toString();
    }
  }
  return normalized;
}

/// 牙板唯一键（名称|机型|线径），对齐桌面端 business_unique_key 的「牙板信息表」。
String dieUniqueKey(String? name, String? machineType, String? wireDiameter) {
  return [
    normalizeText(name),
    normalizeText(machineType),
    normalizeDimension(wireDiameter),
  ].join('|');
}

/// 重复类型：exact 完全重复（阻止保存）、similar 近似重复（提示）。
class DieDuplicateMatch {
  final String kind; // 'exact' | 'similar'
  final Map<String, Object?> record;
  final List<String> differingFields;
  const DieDuplicateMatch({
    required this.kind,
    required this.record,
    required this.differingFields,
  });
}

/// 在已有牙板列表（含 id）中查找重复项。排除 excludeId。
/// [rows] 元素须含 name / machineType / wireDiameter / id 字段。
DieDuplicateMatch? findDieDuplicate(
  Map<String, Object?> candidate,
  List<Map<String, Object?>> rows, {
  String excludeId = '',
}) {
  final candName = '${candidate['name'] ?? ''}';
  final candMachine = '${candidate['machineType'] ?? ''}';
  final candWire = '${candidate['wireDiameter'] ?? ''}';
  final candKey = dieUniqueKey(candName, candMachine, candWire);

  final available = rows
      .where((r) => '${r['id'] ?? ''}' != excludeId)
      .toList();

  // 完全重复：名称|机型|线径 归一化后一致。
  final exact = available.cast<Map<String, Object?>>().where((r) {
    return dieUniqueKey('${r['name'] ?? ''}', '${r['machineType'] ?? ''}',
            '${r['wireDiameter'] ?? ''}') ==
        candKey;
  }).toList();
  if (exact.isNotEmpty) {
    return DieDuplicateMatch(kind: 'exact', record: exact.first, differingFields: []);
  }

  // 近似：名称+机型相同，仅线径不同。
  final sameNameAndMachine = available.cast<Map<String, Object?>>().where((r) {
    return normalizeText('${r['name'] ?? ''}') == normalizeText(candName) &&
        normalizeText('${r['machineType'] ?? ''}') == normalizeText(candMachine);
  }).toList();
  if (sameNameAndMachine.isNotEmpty) {
    return DieDuplicateMatch(
      kind: 'similar',
      record: sameNameAndMachine.first,
      differingFields: ['线径'],
    );
  }

  // 近似：仅名称相同。
  final sameName = available.cast<Map<String, Object?>>().where((r) {
    return normalizeText('${r['name'] ?? ''}') == normalizeText(candName);
  }).toList();
  if (sameName.isNotEmpty) {
    final r = sameName.first;
    final differing = <String>[
      if (normalizeText('${r['machineType'] ?? ''}') != normalizeText(candMachine)) '机型',
      if (normalizeDimension('${r['wireDiameter'] ?? ''}') !=
          normalizeDimension(candWire))
        '线径',
    ].where((s) => s.isNotEmpty).toList();
    return DieDuplicateMatch(kind: 'similar', record: r, differingFields: differing);
  }

  return null;
}
