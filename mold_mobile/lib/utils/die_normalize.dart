/// 牙板/冲头数据规范化与重复检测（对齐桌面端 Rust excel.rs / 前端 duplicateDetection.ts）。
library;

/// 搜索归一化：小写 + 乘号统一为 x（对齐 PC 端 DataTable.normalizeStr）。
/// 兼容 ×、*、x、X 及周围空白，如 M3-24*8 / M3-24x8 / M3-24×8 互相匹配。
String normalizeSearch(String? value) {
  return (value ?? '')
      .toLowerCase()
      .replaceAll(RegExp(r'\s*[xX×*]\s*'), 'x');
}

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

// ---------------------------------------------------------------------------
// 冲头（Punch）规范化与重复检测
// ---------------------------------------------------------------------------

/// 冲头名称归一化（对齐桌面端 normalize_punch_name）：简写 30R → jmrm30。
/// 仅当「数字+字母(p/b/t/f/x/r)+可选『特』」时转换，其余保持原样。
String normalizePunchName(String? value) {
  final normalized = normalizeText(value);
  if (normalized.isEmpty) return normalized;
  final chars = normalized.split('');
  var digitCount = 0;
  for (final ch in chars) {
    if (RegExp(r'^[0-9]$').hasMatch(ch)) {
      digitCount++;
    } else {
      break;
    }
  }
  if (digitCount > 0 && digitCount < chars.length) {
    final letter = chars[digitCount];
    if (RegExp(r'^[pbtfxr]$').hasMatch(letter)) {
      final suffix = chars.sublist(digitCount + 1).join();
      if (suffix.isEmpty || suffix == '特') {
        final number = chars.sublist(0, digitCount).join();
        return 'jm${letter}m$number$suffix';
      }
    }
  }
  return normalized;
}

// ---------------------------------------------------------------------------
// 冲头简写 ↔ 全写 双向转换（对齐桌面端 punchName.ts）
// 简写：数字+字母，如 30R, 26P, 50B
// 全写：JM+字母+空格+M+数字，如 JMR M30, JMP M26, JMB M50
// ---------------------------------------------------------------------------

/// 简写 → 全写：30R → JMR M30, 30R特 → JMR M30 特, 40P-5 → JMP M40-5
/// 大小写有实际含义，头型字母/属性后缀均保留输入原始大小写，不做大小写规整。
/// （如 30r → JMr M30；60T D=14.5 → JMT M60 D=14.5，D 不得小写化）
String? punchToFullName(String? shortCode) {
  final raw = shortCode?.trim() ?? '';
  if (raw.isEmpty) return null;
  final match = RegExp(
          r'^(\d+)([pbtfxr])(?:(特)|([-×x*×].*)|(?:\s+(.+)))?$',
          caseSensitive: false)
      .firstMatch(raw);
  if (match == null) return null;
  final num = match.group(1)!;
  final letter = match.group(2)!;
  final te = match.group(3);
  final dashExtra = match.group(4);
  final spaceExtra = match.group(5);
  final suffix = (te != null) ? '特' : (dashExtra ?? spaceExtra)?.trim();
  if (suffix == null || suffix.isEmpty) return 'JM$letter M$num';
  // 规格后缀（-5 等）连写；属性（D=14.5 等）空格分隔
  return dashExtra != null
      ? 'JM$letter M$num$suffix'
      : 'JM$letter M$num $suffix';
}

/// 全写 → 简写：JMR M30 → 30R, JMR M30 特 → 30R特, JMP M40-5 → 40P-5
/// 大小写有实际含义，头型字母/属性后缀均保留输入原始大小写，不做大小写规整。
/// （如 JMr M30 → 30r；JMT M60 D=14.5 → 60T D=14.5，D 不得小写化）
String? punchToShortCode(String? fullName) {
  final raw = fullName?.trim() ?? '';
  if (raw.isEmpty) return null;
  final match =
      RegExp(r'^jm([pbtfxr])\s*m(\d+)(.*)$', caseSensitive: false)
          .firstMatch(raw);
  if (match == null) return null;
  final letter = match.group(1)!;
  final num = match.group(2)!;
  final tail = match.group(3)?.trim() ?? '';
  if (tail.isEmpty) return '$num$letter';
  if (tail == '特') return '$num$letter特';
  if (RegExp(r'^[-×x*×]').hasMatch(tail)) {
    return '$num$letter$tail';
  }
  return '$num$letter $tail';
}

/// 是否为冲头名称（简写或全写）：简写 `30R`，或全写 `JMR M30`（均不区分字母大小写判定）。
bool isPunchName(String? name) {
  final raw = name?.trim() ?? '';
  if (raw.isEmpty) return false;
  return RegExp(r'^\d+[pbtfxr](?:\D.*)?$', caseSensitive: false)
          .hasMatch(raw) ||
      RegExp(r'^jm[pbtfxr]\s*m\d+', caseSensitive: false).hasMatch(raw);
}

/// 显示用简写（大小写必须准确，不模糊转换）：
/// - 全写（JMR M30）→ 规则内转简写（30R），头型字母跟随输入大小写；
/// - 已是简写（30R / 30r）→ 原样返回，保留原始大小写；
/// - 无法识别的名称 → 原样返回，不做多余转换。
String punchShortDisplay(String? name) {
  final raw = name?.trim() ?? '';
  if (raw.isEmpty) return '';
  // 已是简写 → 原样（不做全写中转，避免引入不必要的大小写变化）
  if (RegExp(r'^\d+[pbtfxr](?:\D.*)?$', caseSensitive: false).hasMatch(raw)) {
    return raw;
  }
  return punchToShortCode(raw) ?? raw;
}

/// 冲头名称搜索匹配（模糊匹配 + 简写/全写兼容 + 大小写容错）：
/// 名称 JMP M20 同时按全写（jmp m20）与简写（20p）参与「包含」判断，
/// 关键字命中任一形式即通过。如 20 / 20P / 20p / M20 / JMP / jmp m20 均命中。
/// 无法识别的名称按原样小写包含匹配。空关键字视为全部命中。
bool punchNameContains(String? name, String? keyword) {
  final raw = name?.trim() ?? '';
  final kw = keyword?.trim() ?? '';
  if (raw.isEmpty) return false;
  if (kw.isEmpty) return true;
  final k = normalizeSearch(kw);
  // 名称的两种形式：全写（如 jmp m20）与简写（如 20p）
  final full = normalizeSearch(punchToFullName(raw) ?? raw);
  final short = normalizeSearch(punchToShortCode(raw) ?? raw);
  // 关键字的两种形式：简写（20p）与全写（jmp m20）
  final kShort = normalizeSearch(punchToShortCode(kw) ?? kw);
  final kFull = normalizeSearch(punchToFullName(kw) ?? kw);
  return full.contains(k) ||
      full.contains(kShort) ||
      short.contains(k) ||
      short.contains(kFull);
}

/// 判断两个冲头名称是否等价（搜索用途，大小写容错）：
/// 20P / 20p / JMP M20 / jmp m20 均等价命中；无法识别按小写原样比较。
/// 与 [punchNameContains] 的区别：此处要求整串等价，不做部分包含。
bool matchPunchNames(String a, String b) {
  if (a.isEmpty || b.isEmpty) return false;
  final sa = normalizeSearch(punchToShortCode(a) ?? a);
  final sb = normalizeSearch(punchToShortCode(b) ?? b);
  return sa.isNotEmpty && sb.isNotEmpty && sa == sb;
}

/// 冲头唯一键（名称|规格|材质），对齐桌面端 business_unique_key 的「冲头信息表」。
String punchUniqueKey(String? name, String? spec, String? material) {
  return [
    normalizePunchName(name),
    normalizeDimension(spec),
    normalizeText(material),
  ].join('|');
}

/// 在已有冲头列表（含 id）中查找重复项。排除 excludeId。
PunchDuplicateMatch? findPunchDuplicate(
  Map<String, Object?> candidate,
  List<Map<String, Object?>> rows, {
  String excludeId = '',
}) {
  final candName = '${candidate['name'] ?? ''}';
  final candSpec = '${candidate['spec'] ?? ''}';
  final candMaterial = '${candidate['material'] ?? ''}';
  final candKey = punchUniqueKey(candName, candSpec, candMaterial);

  final available = rows
      .where((r) => '${r['id'] ?? ''}' != excludeId)
      .toList();

  // 完全重复：名称|规格|材质 归一化后一致。
  final exact = available.cast<Map<String, Object?>>().where((r) {
    return punchUniqueKey('${r['name'] ?? ''}', '${r['spec'] ?? ''}',
            '${r['material'] ?? ''}') ==
        candKey;
  }).toList();
  if (exact.isNotEmpty) {
    return PunchDuplicateMatch(kind: 'exact', record: exact.first, differingFields: []);
  }

  // 近似：名称+规格相同，仅材质不同。
  final sameNameAndSpec = available.cast<Map<String, Object?>>().where((r) {
    return normalizePunchName('${r['name'] ?? ''}') == normalizePunchName(candName) &&
        normalizeDimension('${r['spec'] ?? ''}') == normalizeDimension(candSpec);
  }).toList();
  if (sameNameAndSpec.isNotEmpty) {
    return PunchDuplicateMatch(
      kind: 'similar',
      record: sameNameAndSpec.first,
      differingFields: ['材质'],
    );
  }

  // 近似：仅名称相同。
  final sameName = available.cast<Map<String, Object?>>().where((r) {
    return normalizePunchName('${r['name'] ?? ''}') == normalizePunchName(candName);
  }).toList();
  if (sameName.isNotEmpty) {
    final r = sameName.first;
    final differing = <String>[
      if (normalizeDimension('${r['spec'] ?? ''}') != normalizeDimension(candSpec)) '规格',
      if (normalizeText('${r['material'] ?? ''}') != normalizeText(candMaterial)) '材质',
    ].where((s) => s.isNotEmpty).toList();
    return PunchDuplicateMatch(kind: 'similar', record: r, differingFields: differing);
  }

  return null;
}

/// 冲头重复匹配结果。
class PunchDuplicateMatch {
  final String kind; // 'exact' | 'similar'
  final Map<String, Object?> record;
  final List<String> differingFields;
  const PunchDuplicateMatch({
    required this.kind,
    required this.record,
    required this.differingFields,
  });
}
