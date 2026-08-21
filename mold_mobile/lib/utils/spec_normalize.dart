/// 规格/尺寸文本解析器：输入即归一（对齐 PC 端 src/utils/specNormalize.ts）。
///
/// 职责：预处理符号归一 → 语义识别（乘号组合/范围/对称公差/非对称公差/纯数字/编码/文本）
/// → 生成规范显示值 + 规范键。
library;

enum SpecKind { pair, range, tolerance, plain, code, text }

class ParsedSpec {
  final SpecKind kind;
  final String display;
  final String key;
  final String? prefix;
  final String? suffix;
  final String? warning;

  final double? a;
  final double? b;
  final double? from;
  final double? to;
  final double? nominal;
  final double? upper;
  final double? lower;
  final double? value;

  ParsedSpec({
    required this.kind,
    required this.display,
    required this.key,
    this.prefix,
    this.suffix,
    this.warning,
    this.a,
    this.b,
    this.from,
    this.to,
    this.nominal,
    this.upper,
    this.lower,
    this.value,
  });
}

const _bodySource =
    '[+-]?\\d+(?:\\.\\d+)?(?:\\s*[±~×*xX+/\\-−‐]\\s*[+-]?\\d+(?:\\.\\d+)?)*';
final _prefixRe =
    RegExp(r'^(?:[Φφ∅]|(?:[A-Za-z]{1,3}\s*[=：:]\s*)|(?:介|垫)\s*)+');

/// 格式化数字：消除浮点误差、去多余尾零。
String fmtNumber(double value, {int maxDecimals = 3}) {
  if (!value.isFinite) return value.toString();
  const scale = 1000.0; // 10^3
  final rounded = (value * scale).round() / scale;
  var text = rounded.toString();
  if (text.contains('.')) {
    text = text.replaceAll(RegExp(r'\.?0+$'), '');
  }
  return text;
}

String signText(double value) {
  return value >= 0 ? '+${fmtNumber(value)}' : '-${fmtNumber(value.abs())}';
}

/// 预处理：全角转半角、符号归一、空白压缩、乘号统一为 ×。
String preprocessSpecText(String? raw) {
  var text = (raw ?? '').replaceAll(RegExp(r'[～〜]'), '~');
  text = text
      .replaceAll('−', '-')
      .replaceAll('‐', '-')
      .replaceAll('＋', '+')
      .replaceAll('－', '-')
      .replaceAll('＊', '*')
      .replaceAll(RegExp(r'[×xX*]'), '×');
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return text;
}

class _SplitParts {
  final String prefix;
  final String body;
  final String suffix;
  final bool whole;
  _SplitParts(this.prefix, this.body, this.suffix, this.whole);
}

/// 从文本切出 前缀 / 主体 / 后缀。
_SplitParts _splitParts(String preprocessed) {
  var rest = preprocessed;
  var prefix = '';
  final prefixMatch = _prefixRe.firstMatch(rest);
  if (prefixMatch != null) {
    prefix = prefixMatch.group(0)!.trim();
    rest = rest.substring(prefixMatch.group(0)!.length).trim();
  }

  final bodyMatch = RegExp('^($_bodySource)').firstMatch(rest);
  if (bodyMatch == null || bodyMatch.group(1)!.isEmpty) {
    return _SplitParts(prefix, '', '', true);
  }
  final body = bodyMatch.group(1)!;
  final suffix = rest.substring(body.length).trim();
  if (suffix.isNotEmpty) {
    // 只有说明性文本（含字母/中文）才算真后缀
    if (RegExp(r'[A-Za-z\u4e00-\u9fff]').hasMatch(suffix)) {
      return _SplitParts(prefix, body, suffix, false);
    }
    return _SplitParts(prefix, '', '', true);
  }
  return _SplitParts(prefix, body, '', false);
}

class _Token {
  final String op;
  final double num;
  _Token(this.op, this.num);
}

List<_Token> _tokenizeBody(String body) {
  final tokens = <_Token>[];
  var rest = body;
  final first = RegExp(r'^([+-]?)(\d+(?:\.\d+)?)').firstMatch(rest);
  if (first == null) return tokens;
  tokens.add(_Token('', double.parse('${first.group(1)}${first.group(2)}')));
  rest = rest.substring(first.group(0)!.length);

  final tail = RegExp(r'^\s*([±~×+/\\-])\s*([+-]?)(\d+(?:\.\d+)?)');
  while (rest.isNotEmpty) {
    final match = tail.firstMatch(rest);
    if (match == null) break;
    final sign = match.group(2) == '-' ? '-' : '';
    tokens.add(_Token(
      match.group(1)!,
      double.parse('$sign${match.group(3)}'),
    ));
    rest = rest.substring(match.group(0)!.length);
  }
  return tokens;
}

String _buildDisplay(ParsedSpec parsed) {
  if (parsed.kind == SpecKind.code || parsed.kind == SpecKind.text) {
    return parsed.display;
  }
  final prefix =
      (parsed.prefix?.isNotEmpty ?? false) ? '${parsed.prefix} ' : '';
  final suffix =
      (parsed.suffix?.isNotEmpty ?? false) ? ' ${parsed.suffix}' : '';
  String body;
  switch (parsed.kind) {
    case SpecKind.pair:
      body = '${fmtNumber(parsed.a!)} × ${fmtNumber(parsed.b!)}';
      break;
    case SpecKind.range:
      body = '${fmtNumber(parsed.from!)} ~ ${fmtNumber(parsed.to!)}';
      break;
    case SpecKind.tolerance:
      {
        final nominal = fmtNumber(parsed.nominal!);
        final upper = parsed.upper!;
        final lower = parsed.lower!;
        if (upper == 0 && lower == 0) {
          body = nominal;
        } else if (upper == 0) {
          body = '$nominal ${signText(lower)}';
        } else if (lower == 0) {
          body = '$nominal ${signText(upper)}';
        } else if (upper.abs() == lower.abs()) {
          body = '$nominal ± ${fmtNumber(upper.abs())}';
        } else {
          body = '$nominal ${signText(upper)} / ${signText(lower)}';
        }
        break;
      }
    case SpecKind.plain:
      body = fmtNumber(parsed.value!);
      break;
    default:
      body = parsed.display;
  }
  return '$prefix$body$suffix';
}

String _buildKey(ParsedSpec parsed) {
  if (parsed.kind == SpecKind.code || parsed.kind == SpecKind.text) {
    return parsed.display
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('×', 'x')
        .toLowerCase();
  }
  final prefix = (parsed.prefix?.isNotEmpty ?? false)
      ? parsed.prefix!.replaceAll(RegExp(r'\s+'), '')
      : '';
  final suffix = (parsed.suffix?.isNotEmpty ?? false)
      ? parsed.suffix!.replaceAll(RegExp(r'\s+'), '')
      : '';
  String body;
  switch (parsed.kind) {
    case SpecKind.pair:
      body = '${fmtNumber(parsed.a!)}x${fmtNumber(parsed.b!)}';
      break;
    case SpecKind.range:
      body = '${fmtNumber(parsed.from!)}~${fmtNumber(parsed.to!)}';
      break;
    case SpecKind.tolerance:
      {
        final nominal = fmtNumber(parsed.nominal!);
        final upper = parsed.upper!;
        final lower = parsed.lower!;
        if (upper == 0 && lower == 0) {
          body = nominal;
        } else if (upper == 0) {
          body = '$nominal${signText(lower)}';
        } else if (lower == 0) {
          body = '$nominal${signText(upper)}';
        } else if (upper.abs() == lower.abs()) {
          body = '$nominal±${fmtNumber(upper.abs())}';
        } else {
          body = '$nominal${signText(upper)}/${signText(lower)}';
        }
        break;
      }
    case SpecKind.plain:
      body = fmtNumber(parsed.value!);
      break;
    default:
      body = parsed.display;
  }
  return '$prefix$body$suffix'.toLowerCase();
}

/// 解析规格文本（对齐 PC 端 parseSpecText）。
ParsedSpec parseSpecText(String? raw) {
  final preprocessed = preprocessSpecText(raw);
  if (preprocessed.isEmpty) {
    return ParsedSpec(kind: SpecKind.text, display: '', key: '');
  }

  final parts = _splitParts(preprocessed);
  if (parts.body.isEmpty || parts.whole) {
    final kind = RegExp(r'[A-Za-z#]|[\u4e00-\u9fff]').hasMatch(preprocessed)
        ? SpecKind.code
        : SpecKind.text;
    return ParsedSpec(
      kind: kind,
      display: preprocessed,
      key: preprocessed
          .replaceAll(RegExp(r'\s+'), '')
          .replaceAll('×', 'x')
          .toLowerCase(),
      prefix: parts.prefix.isEmpty ? null : parts.prefix,
    );
  }

  final tokens = _tokenizeBody(parts.body);
  var parsed = ParsedSpec(
    kind: SpecKind.text,
    display: preprocessed,
    key: preprocessed,
    prefix: parts.prefix.isEmpty ? null : parts.prefix,
    suffix: parts.suffix.isEmpty ? null : parts.suffix,
  );

  if (tokens.length == 1) {
    parsed = ParsedSpec(
        kind: SpecKind.plain,
        value: tokens[0].num,
        display: preprocessed,
        key: preprocessed,
        prefix: parsed.prefix,
        suffix: parsed.suffix);
  } else if (tokens.length == 2) {
    final op = tokens[1].op;
    final first = tokens[0].num;
    final second = tokens[1].num;
    if (op == '×') {
      parsed = ParsedSpec(
          kind: SpecKind.pair,
          a: first,
          b: second,
          display: preprocessed,
          key: preprocessed,
          prefix: parsed.prefix,
          suffix: parsed.suffix);
    } else if (op == '~') {
      parsed = ParsedSpec(
        kind: SpecKind.range,
        from: first,
        to: second,
        display: preprocessed,
        key: preprocessed,
        prefix: parsed.prefix,
        suffix: parsed.suffix,
        warning: first > second
            ? '范围起点 ${fmtNumber(first)} 大于终点 ${fmtNumber(second)}'
            : null,
      );
    } else if (op == '±') {
      parsed = ParsedSpec(
          kind: SpecKind.tolerance,
          nominal: first,
          upper: second.abs(),
          lower: -second.abs(),
          display: preprocessed,
          key: preprocessed,
          prefix: parsed.prefix,
          suffix: parsed.suffix);
    } else if (op == '/') {
      parsed = ParsedSpec(
          kind: SpecKind.text,
          display: preprocessed,
          key: preprocessed,
          prefix: parsed.prefix,
          suffix: parsed.suffix);
    } else if (op == '+' || op == '-') {
      if (second > first) {
        parsed = ParsedSpec(
            kind: SpecKind.range,
            from: first,
            to: second,
            display: preprocessed,
            key: preprocessed,
            prefix: parsed.prefix,
            suffix: parsed.suffix);
      } else if (op == '-') {
        parsed = ParsedSpec(
            kind: SpecKind.tolerance,
            nominal: first,
            upper: 0,
            lower: -second.abs(),
            display: preprocessed,
            key: preprocessed,
            prefix: parsed.prefix,
            suffix: parsed.suffix);
      } else {
        parsed = ParsedSpec(
            kind: SpecKind.tolerance,
            nominal: first,
            upper: second.abs(),
            lower: 0,
            display: preprocessed,
            key: preprocessed,
            prefix: parsed.prefix,
            suffix: parsed.suffix);
      }
    }
  } else if (tokens.length == 3) {
    final t0 = tokens[0];
    final t1 = tokens[1];
    final t2 = tokens[2];
    if ((t1.op == '+' || t1.op == '-') && t2.op == '/') {
      parsed = ParsedSpec(
        kind: SpecKind.tolerance,
        nominal: t0.num,
        upper: t1.op == '-' ? -t1.num.abs() : t1.num.abs(),
        lower: t2.num,
        display: preprocessed,
        key: preprocessed,
        prefix: parsed.prefix,
        suffix: parsed.suffix,
      );
    }
  }

  // 公差带校验：上极限 ≥ 下极限
  if (parsed.kind == SpecKind.tolerance && parsed.nominal != null) {
    final upperLimit = parsed.nominal! + parsed.upper!;
    final lowerLimit = parsed.nominal! + parsed.lower!;
    if (upperLimit < lowerLimit) {
      parsed = ParsedSpec(
        kind: parsed.kind,
        display: parsed.display,
        key: parsed.key,
        prefix: parsed.prefix,
        suffix: parsed.suffix,
        nominal: parsed.nominal,
        upper: parsed.upper,
        lower: parsed.lower,
        warning:
            '公差带无效：上极限 ${fmtNumber(upperLimit)} 小于下极限 ${fmtNumber(lowerLimit)}',
      );
    }
  }

  // 无法解析为数值语义时降级为 code
  if (parsed.kind == SpecKind.text &&
      RegExp(r'[A-Za-z#]|[\u4e00-\u9fff]').hasMatch(preprocessed)) {
    parsed = ParsedSpec(
      kind: SpecKind.code,
      display: parsed.display,
      key: parsed.key,
      prefix: parsed.prefix,
      suffix: parsed.suffix,
    );
  }

  final display = _buildDisplay(parsed);
  final key = _buildKey(parsed);
  return ParsedSpec(
    kind: parsed.kind,
    display: display,
    key: key,
    prefix: parsed.prefix,
    suffix: parsed.suffix,
    warning: parsed.warning,
    a: parsed.a,
    b: parsed.b,
    from: parsed.from,
    to: parsed.to,
    nominal: parsed.nominal,
    upper: parsed.upper,
    lower: parsed.lower,
    value: parsed.value,
  );
}
