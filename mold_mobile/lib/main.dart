/// 模具管理 · 移动版入口。
/// 底部导航 6 Tab：首页 / 螺丝 / 牙板 / 冲头 / 助手 / 更多。
library;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'data/db_service.dart';
import 'services/app_log.dart';
import 'services/sync_service.dart';
import 'ui/agent_page.dart';
import 'ui/die_page.dart';
import 'ui/home_page.dart';
import 'ui/more_page.dart';
import 'ui/punch_page.dart';
import 'ui/screw_spec_page.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 全局错误日志捕获（写入本地文件，设置页可查看/复制）
  AppLog.install();
  // 恢复上次选择的主题（深色/浅色/跟随系统）
  await ThemeController.instance.load();
  // 启动时打开本地数据库（存在则读，不存在则待同步）
  try {
    await DbService.instance.open();
  } catch (e) {
    AppLog.log('打开本地数据库失败: $e');
  }
  runApp(const MoldMobileApp());
}

class MoldMobileApp extends StatelessWidget {
  const MoldMobileApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.instance.notifier,
      builder: (context, mode, _) {
        return MaterialApp(
          title: '模具管理',
          debugShowCheckedModeBanner: false,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          themeMode: mode,
          // 关闭主题切换动画：全局颜色 getter 是立即跳变的，
          // Material 组件若做渐变过渡会导致切换瞬间黑白混色（过渡期）。
          themeAnimationDuration: Duration.zero,
          home: const HomeShell(),
        );
      },
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // 预取同步状态（供首页展示）
    SyncService.instance.lastSyncAt();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomePage(onSwitchTab: (i) => setState(() => _index = i)),
      const ScrewSpecPage(),
      const DiePage(),
      const PunchPage(),
      const AgentPage(),
      const MorePage(),
    ];
    return Scaffold(
      backgroundColor: kBg,
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        height: 62,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: '首页',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_suggest_outlined),
            selectedIcon: Icon(Icons.settings_suggest),
            label: '螺丝',
          ),
          NavigationDestination(
            icon: Icon(Icons.grid_on_outlined),
            selectedIcon: Icon(Icons.grid_on),
            label: '牙板',
          ),
          NavigationDestination(
            icon: Icon(Icons.gesture_outlined),
            selectedIcon: Icon(Icons.gesture),
            label: '冲头',
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome),
            label: '助手',
          ),
          NavigationDestination(
            icon: Icon(Icons.more_horiz),
            selectedIcon: Icon(Icons.more_horiz),
            label: '更多',
          ),
        ],
      ),
    );
  }
}
