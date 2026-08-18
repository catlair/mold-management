import 'package:flutter/material.dart';

import '../../utils/spec_normalize.dart';

/// 渲染规格值（含公差）的公共组件。
///
/// 非对称公差（如 `99+0.05/-0.02`）渲染为 nominal + 右上/右下上下偏差小字；
/// 其余值（对称 ±、单边、范围、空）原样显示。
///
/// 提供三种使用形态：
/// - [ToleranceText]：完整 Widget（独立渲染，用于详情 Column 列表）
/// - [asInlineSpan]：InlineSpan（嵌入 RichText 内部，与 label 同行，用于紧凑列表）
/// - [asStackedWidget]：Widget（独立 Row + 上下堆叠 Column，可嵌入任意父级）
class ToleranceText extends StatelessWidget {
  const ToleranceText(this.value, {super.key, this.style, this.smallStyle});

  final String value;
  final TextStyle? style;
  final TextStyle? smallStyle;

  @override
  Widget build(BuildContext context) {
    return asStackedWidget(value, style: style, smallStyle: smallStyle);
  }

  /// 共享的格式化与判断逻辑。
  static _AsymResult _resolve(String value) {
    if (value.isEmpty) return _AsymResult.plain(value);
    final parsed = parseSpecText(value);
    final nominal = parsed.nominal;
    final upper = parsed.upper;
    final lower = parsed.lower;
    final isAsym = parsed.kind == SpecKind.tolerance &&
        nominal != null &&
        upper != null &&
        lower != null &&
        upper != 0 &&
        lower != 0 &&
        upper.abs() != lower.abs();
    if (!isAsym) return _AsymResult.plain(value);
    return _AsymResult.asymmetric(nominal, upper, lower);
  }

  static String _fmt(double v) {
    if (v == v.truncateToDouble()) return v.toInt().toString();
    var s = v.toStringAsFixed(3);
    if (s.contains('.')) {
      s = s.replaceAll(RegExp(r'0+$'), '');
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /// 生成独立 Widget（用于详情 Column 列表）。
  static Widget asStackedWidget(String value, {TextStyle? style, TextStyle? smallStyle}) {
    final r = _resolve(value);
    if (!r.isAsym) {
      return Text(value, style: style);
    }
    final nominalStr = _fmt(r.nominal!);
    final upStr = '${r.upper! >= 0 ? '+' : '-'}${_fmt(r.upper!.abs())}';
    final downStr = '${r.lower! >= 0 ? '+' : '-'}${_fmt(r.lower!.abs())}';
    final defaultStyle = style ?? const TextStyle(color: Colors.white);
    final defaultSmall = smallStyle ??
        defaultStyle.copyWith(
            fontSize: (defaultStyle.fontSize ?? 14) * 0.7, height: 1.0);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(nominalStr,
            style: defaultStyle.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(width: 3),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(upStr, style: defaultSmall),
            Text(downStr, style: defaultSmall),
          ],
        ),
      ],
    );
  }

  /// 生成 InlineSpan（用于嵌入 RichText，与 label 同行紧凑列表）。
  static InlineSpan asInlineSpan(String value,
      {TextStyle? valueStyle, TextStyle? smallStyle}) {
    final r = _resolve(value);
    if (!r.isAsym) {
      return TextSpan(text: value, style: valueStyle);
    }
    final nominalStr = _fmt(r.nominal!);
    final upStr = '${r.upper! >= 0 ? '+' : '-'}${_fmt(r.upper!.abs())}';
    final downStr = '${r.lower! >= 0 ? '+' : '-'}${_fmt(r.lower!.abs())}';
    final defaultStyle = valueStyle ?? const TextStyle(color: Colors.white);
    final defaultSmall = smallStyle ??
        defaultStyle.copyWith(
            fontSize: (defaultStyle.fontSize ?? 13) * 0.73, height: 1.0);
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(nominalStr,
              style: defaultStyle.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(width: 2),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(upStr, style: defaultSmall),
              Text(downStr, style: defaultSmall),
            ],
          ),
        ],
      ),
    );
  }
}

class _AsymResult {
  _AsymResult.plain(this.plainText)
      : isAsym = false,
        nominal = null,
        upper = null,
        lower = null;
  _AsymResult.asymmetric(this.nominal, this.upper, this.lower)
      : isAsym = true,
        plainText = '';

  final bool isAsym;
  final String plainText;
  final double? nominal;
  final double? upper;
  final double? lower;
}