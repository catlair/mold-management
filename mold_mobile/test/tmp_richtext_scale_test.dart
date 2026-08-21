import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mold_mobile/ui/widgets/tolerance_text.dart';

Future<double> measure(
    WidgetTester tester, double scaler, Widget textWidget) async {
  final key = GlobalKey();
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scaler)),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: UnconstrainedBox(
          child: Container(key: key, child: textWidget),
        ),
      ),
    ),
  );
  return tester.firstRenderObject<RenderBox>(find.byKey(key)).size.width;
}

void main() {
  testWidgets('Text.rich 列表数据随 textScaler 缩放', (tester) async {
    // 普通 label + value（模拟 screw_spec_page _kv 普通值）
    final plain1 = await measure(
      tester,
      1.0,
      const Text.rich(TextSpan(children: [
        TextSpan(text: '客户 ', style: TextStyle(fontSize: 12.5)),
        TextSpan(
            text: '宏丰',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
      ])),
    );
    final plain15 = await measure(
      tester,
      1.5,
      const Text.rich(TextSpan(children: [
        TextSpan(text: '客户 ', style: TextStyle(fontSize: 12.5)),
        TextSpan(
            text: '宏丰',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
      ])),
    );

    // 非对称公差 WidgetSpan（模拟 ToleranceText.asInlineSpan）
    final asym1 = await measure(
      tester,
      1.0,
      Text.rich(TextSpan(children: [
        ToleranceText.asInlineSpan('99+0.05/-0.02',
            valueStyle: const TextStyle(fontSize: 13)),
      ])),
    );
    final asym15 = await measure(
      tester,
      1.5,
      Text.rich(TextSpan(children: [
        ToleranceText.asInlineSpan('99+0.05/-0.02',
            valueStyle: const TextStyle(fontSize: 13)),
      ])),
    );

    debugPrint('plain  @1.0=$plain1   @1.5=$plain15');
    debugPrint('asym   @1.0=$asym1    @1.5=$asym15');

    expect(plain15, greaterThan(plain1 * 1.2),
        reason: '普通列表数据应随 textScaler 放大');
    expect(asym15, greaterThan(asym1 * 1.2),
        reason: '非对称公差 WidgetSpan 应随 textScaler 放大');
  });
}
