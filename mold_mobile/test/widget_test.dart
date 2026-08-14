// 移动版冒烟测试：App 能启动、底部导航 5 个 Tab 渲染。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mold_mobile/main.dart';

void main() {
  testWidgets('shell renders 5 tabs', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MoldMobileApp());
    await tester.pump();

    expect(find.text('首页'), findsWidgets);
    expect(find.text('螺丝'), findsWidgets);
    expect(find.text('牙板'), findsWidgets);
    expect(find.text('库存'), findsWidgets);
    expect(find.text('更多'), findsWidgets);
  });
}
