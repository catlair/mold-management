import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/ui/widgets/tolerance_text.dart';

Future<double> measure(WidgetTester tester, double scaler, String value,
    bool asym) async {
  final key = GlobalKey();
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scaler)),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: UnconstrainedBox(
          child: Container(
            key: key,
            child: asym
                ? ToleranceText.asStackedWidget(value,
                    style: const TextStyle(fontSize: 13))
                : Text(value, style: const TextStyle(fontSize: 13)),
          ),
        ),
      ),
    ),
  );
  final render = tester.firstRenderObject<RenderBox>(find.byKey(key));
  return render.size.width;
}

void main() {
  testWidgets('列表数据随 textScaler 缩放', (tester) async {
    // 普通值（RichText 内的纯 TextSpan / 普通 Text）
    final plain1 = await measure(tester, 1.0, 'M20-5', false);
    final plain15 = await measure(tester, 1.5, 'M20-5', false);
    debugPrint('plain width@1.0=$plain1, @1.5=$plain15');
    // 非对称公差值（WidgetSpan / asStackedWidget）
    const asym = '99+0.05/-0.02';
    final asym1 = await measure(tester, 1.0, asym, true);
    final asym15 = await measure(tester, 1.5, asym, true);
    debugPrint('asym width@1.0=$asym1, @1.5=$asym15');
    expect(plain15, greaterThan(plain1 * 1.2),
        reason: '普通列表数据应随 textScaler 放大');
    expect(asym15, greaterThan(asym1 * 1.2),
        reason: '公差列表数据应随 textScaler 放大');
  });
}
