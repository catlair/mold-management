/// 模具管理 · 移动版入口。
/// 底部导航 6 Tab：首页 / 螺丝 / 牙板 / 冲头 / 助手 / 更多。
/// PWA（Web）：登录门禁（安全加固）+ 宽屏 NavigationRail 适配。
library;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/db_service.dart';
import 'services/app_log.dart';
import 'services/auth_service.dart';
import 'services/font_loader.dart';
import 'services/connectivity_service.dart';
import 'services/sync_service.dart';
import 'ui/agent_page.dart' deferred as agent_lib;
import 'ui/die_page.dart';
import 'ui/home_page.dart';
import 'ui/login_page.dart';
import 'ui/more_page.dart';
import 'ui/punch_page.dart';
import 'ui/screw_spec_page.dart';
import 'ui/tdesign_theme.dart';
import 'ui/theme.dart';
import 'ui/font_size.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 全局错误日志捕获（写入本地文件，设置页可查看/复制）
  AppLog.install();
  // 在线状态监听（离线时禁用写入入口）
  ConnectivityService.instance.init();
  // 恢复上次选择的主题（深色/浅色/跟随系统）
  await ThemeController.instance.load();
  // 恢复上次选择的字号档位（标准/大/特大，大字模式）
  await FontSizeController.instance.load();
  // 启动时打开本地数据库（存在则读，不存在则待同步）
  try {
    await DbService.instance.open();
  } catch (e) {
    AppLog.log('打开本地数据库失败: $e');
  }
  // PWA 安全加固：Web 端初始化 Supabase（anon key），供登录门禁判断会话。
  try {
    await AuthService.instance.ensureInitialized();
  } catch (e) {
    AppLog.log('初始化 Supabase 失败: $e');
  }
  // Web 端从 CF 同源加载中文字体（simhei.woff2，由 worker/静态资源托管），
  // 注册为 SimHei 供全局 fontFamilyFallback 使用，不打包进产物、不依赖 gstatic 第三方。
  // 加载失败仅记日志，不阻塞启动（fallback 到系统字体）。
  try {
    await CjkFontLoader.instance.load();
  } catch (e) {
    AppLog.log('加载中文字体失败: $e');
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
        return ValueListenableBuilder<FontSizeTier>(
          valueListenable: FontSizeController.instance.notifier,
          builder: (context, tier, _) {
            return MediaQuery(
              // 应用全局字号缩放（大字模式）。clamp 限制范围，避免极端档位溢出界面。
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(tier.factor),
              ),
              child: MaterialApp(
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
                // 主题/字号档位切换瞬时完成，避免过渡期闪屏
                themeAnimationDuration: Duration.zero,
                // 关键：主题模式/字号档位变化时用 KeyedSubtree 强制重建整棵子树。
                // 页面里大量使用全局颜色 getter（kBg/kSurface 等），它们不依赖
                // Theme InheritedWidget，MaterialApp 切换 themeMode 不会触发页面重建；
                // 用「key = 主题模式+字号档位」强制 rebuild，颜色 getter 才会重新求值生效。
                builder: (context, child) => withMoldTdTheme(
                  context,
                  KeyedSubtree(
                    key: ValueKey('$mode|$tier'),
                    child: child!,
                  ),
                ),
                home: const _RootGate(),
              ),
            );
          },
        );
      },
    );
  }
}

/// 入口门禁：APK/PWA 全平台未登录时显示登录页，已登录直接进入主界面。
class _RootGate extends StatefulWidget {
  const _RootGate();

  @override
  State<_RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<_RootGate> {
  late bool _loggedIn = AuthService.instance.isLoggedIn;
  bool _autoLoggingIn = false;
  String? _autoLoginError;

  @override
  void initState() {
    super.initState();
    _tryUrlAutoLogin();
  }

  /// URL 直连自动登录：地址栏带 ?u=账号&p=密码 时，无需进登录页直接登录。
  Future<void> _tryUrlAutoLogin() async {
    // 已登录或非 Web（APK 无 URL）无需处理
    if (_loggedIn || !AuthService.instance.isWeb) return;
    if (AuthService.instance.urlCredentials == null) return;
    setState(() => _autoLoggingIn = true);
    final error = await AuthService.instance.loginFromUrl();
    if (!mounted) return;
    if (error == null) {
      // 登录成功：清掉地址栏中的明文密码参数
      AuthService.instance.clearUrlCredentials();
      setState(() {
        _loggedIn = true;
        _autoLoggingIn = false;
      });
    } else {
      setState(() {
        _autoLoggingIn = false;
        _autoLoginError = error;
      });
    }
  }

  void _onLoginSuccess() => setState(() => _loggedIn = true);

  @override
  Widget build(BuildContext context) {
    // 全平台（APK/PWA）登录门禁：未登录一律显示登录页。
    if (_loggedIn) {
      return const HomeShell();
    }
    if (_autoLoggingIn) {
      return const _AutoLoginLoading();
    }
    return LoginPage(onLoginSuccess: _onLoginSuccess, initialError: _autoLoginError);
  }
}

/// URL 直连登录中的过渡界面（避免白屏闪烁）。
class _AutoLoginLoading extends StatelessWidget {
  const _AutoLoginLoading();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(height: 16),
            Text('正在自动登录…', style: TextStyle(color: kTextDim, fontSize: 13)),
          ],
        ),
      ),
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
  // agent_page 走 deferred import（代码分割）：首屏不打包其体积，首次进入再加载。
  bool _agentReady = false;

  static const String _kTabIndexKey = 'home_tab_index';
  // 各 Tab 允许持久化的索引集合：首页/螺丝/牙板/冲头/助手/更多。
  static const int _kTabCount = 6;

  @override
  void initState() {
    super.initState();
    // 恢复上次选中的 Tab（PWA/移动端刷新或重启后回到浏览页而非首页）。
    _restoreTabIndex();
    // 预取同步状态（供首页展示）
    SyncService.instance.lastSyncAt();
    // 后台预加载「助手」模块（不阻塞首屏渲染）
    agent_lib.loadLibrary().then((_) {
      if (mounted) setState(() => _agentReady = true);
    }).catchError((e) {
      AppLog.log('预加载 agent_page 失败: $e');
    });
  }

  /// 从本地偏好恢复上次浏览的 Tab 索引。
  Future<void> _restoreTabIndex() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final saved = sp.getInt(_kTabIndexKey);
      if (saved != null && saved >= 0 && saved < _kTabCount) {
        if (mounted) setState(() => _index = saved);
      }
    } catch (_) {
      // 读取失败保持首页
    }
  }

  /// 切换 Tab 并持久化索引，刷新/重启后仍停留在当前浏览页。
  void _switchTab(int i) {
    setState(() => _index = i);
    SharedPreferences.getInstance().then((sp) {
      sp.setInt(_kTabIndexKey, i);
    }).catchError((_) {});
  }

  Widget _agentTab() {
    if (_agentReady) return agent_lib.AgentPage();
    return const Center(child: CircularProgressIndicator());
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomePage(onSwitchTab: _switchTab),
      const ScrewSpecPage(),
      const DiePage(),
      const PunchPage(),
      _agentTab(),
      const MorePage(),
    ];
    final isWide = MediaQuery.sizeOf(context).width > 840;
    if (isWide) {
      // 宽屏（PC/平板浏览器）：NavigationRail + 内容区，充分利用横向空间。
      return Scaffold(
        backgroundColor: kBg,
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: _switchTab,
              backgroundColor: kSurface,
              indicatorColor: kPrimary.withValues(alpha: 0.16),
              selectedIconTheme:
                  IconThemeData(color: kPrimary),
              selectedLabelTextStyle: TextStyle(
                  color: kPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
              unselectedIconTheme: IconThemeData(color: kTextDim),
              unselectedLabelTextStyle:
                  TextStyle(color: kTextDim, fontSize: 12),
              labelType: NavigationRailLabelType.all,
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: Text('首页'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.settings_suggest_outlined),
                  selectedIcon: Icon(Icons.settings_suggest),
                  label: Text('螺丝'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.grid_on_outlined),
                  selectedIcon: Icon(Icons.grid_on),
                  label: Text('牙板'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.gesture_outlined),
                  selectedIcon: Icon(Icons.gesture),
                  label: Text('冲头'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.auto_awesome_outlined),
                  selectedIcon: Icon(Icons.auto_awesome),
                  label: Text('助手'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.more_horiz),
                  selectedIcon: Icon(Icons.more_horiz),
                  label: Text('更多'),
                ),
              ],
            ),
            const VerticalDivider(width: 1, thickness: 1),
            Expanded(child: IndexedStack(index: _index, children: pages)),
          ],
        ),
      );
    }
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
