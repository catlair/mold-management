/// 主题：深色/浅色双主题 + 全局切换状态。
/// 所有页面通过 kXxx 全局颜色常量取色；切换主题时由 [ThemeController]
/// 通知 MaterialApp 重建整棵树，颜色 getter 随即返回新模式对应值。
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------------------
// 深色主题颜色（默认）
// ---------------------------------------------------------------------------
const Color kBgDark = Color(0xFF16181D);
const Color kSurfaceDark = Color(0xFF1E2128);
const Color kCardDark = Color(0xFF252933);
const Color kBorderDark = Color(0xFF484E60);
const Color kTextDark = Color(0xFFE8EAF0);
const Color kTextDimDark = Color(0xFF9AA3B2);
const Color kPrimaryDark = Color(0xFF4A7DFF);
const Color kSecondaryDark = Color(0xFF8B5CF6);
const Color kPunchDark = Color(0xFF4A7DFF);
const Color kDieDark = Color(0xFF46A758);
const Color kTagGrayDark = Color(0xFF9AA3B2);
const Color kDangerDark = Color(0xFFE5484D);
const Color kWarnDark = Color(0xFFF5A623);
const Color kOkDark = Color(0xFF46A758);

// ---------------------------------------------------------------------------
// 浅色主题颜色
// ---------------------------------------------------------------------------
const Color kBgLight = Color(0xFFF5F6FA);
const Color kSurfaceLight = Color(0xFFFFFFFF);
const Color kCardLight = Color(0xFFFFFFFF);
const Color kBorderLight = Color(0xFFE2E5EC);
const Color kTextLight = Color(0xFF1C2027);
const Color kTextDimLight = Color(0xFF667085);
const Color kPrimaryLight = Color(0xFF3D6FE0);
const Color kSecondaryLight = Color(0xFF7C5CE0);
const Color kPunchLight = Color(0xFF3D6FE0);
const Color kDieLight = Color(0xFF2F9E57);
const Color kTagGrayLight = Color(0xFF667085);
const Color kDangerLight = Color(0xFFD5484D);
const Color kWarnLight = Color(0xFFD98E04);
const Color kOkLight = Color(0xFF2F9E57);

// ---------------------------------------------------------------------------
// 全局动态颜色（页面取色入口）
// ---------------------------------------------------------------------------
bool get _isDark {
  final mode = ThemeController.instance.mode;
  return switch (mode) {
    ThemeMode.light => false,
    ThemeMode.dark => true,
    ThemeMode.system => WidgetsBinding.instance.platformDispatcher
        .platformBrightness == Brightness.dark,
  };
}

Color get kBg => _isDark ? kBgDark : kBgLight;
Color get kSurface => _isDark ? kSurfaceDark : kSurfaceLight;
Color get kCard => _isDark ? kCardDark : kCardLight;
Color get kBorder => _isDark ? kBorderDark : kBorderLight;
Color get kText => _isDark ? kTextDark : kTextLight;
Color get kTextDim => _isDark ? kTextDimDark : kTextDimLight;
Color get kPrimary => _isDark ? kPrimaryDark : kPrimaryLight;
Color get kSecondary => _isDark ? kSecondaryDark : kSecondaryLight;
Color get kPunch => _isDark ? kPunchDark : kPunchLight;
Color get kDie => _isDark ? kDieDark : kDieLight;
Color get kTagGray => _isDark ? kTagGrayDark : kTagGrayLight;
Color get kDanger => _isDark ? kDangerDark : kDangerLight;
Color get kWarn => _isDark ? kWarnDark : kWarnLight;
Color get kOk => _isDark ? kOkDark : kOkLight;

/// 主题切换控制器：全局单例，监听者会在模式变化时收到通知（用于重建 app）。
class ThemeController {
  ThemeController._();
  static final ThemeController instance = ThemeController._();

  static const String _kModeKey = 'theme_mode';
  static const String _kSystem = 'system';
  static const String _kLight = 'light';
  static const String _kDark = 'dark';

  ThemeMode _mode = ThemeMode.system;
  ThemeMode get mode => _mode;

  final ValueNotifier<ThemeMode> notifier =
      ValueNotifier<ThemeMode>(ThemeMode.system);

  /// 从本地偏好恢复上次选择。
  Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_kModeKey) ?? _kSystem;
      _mode = switch (raw) {
        _kLight => ThemeMode.light,
        _kDark => ThemeMode.dark,
        _kSystem => ThemeMode.system,
        _ => ThemeMode.system,
      };
      notifier.value = _mode;
    } catch (_) {
      // 读取失败保持默认（跟随系统）
    }
  }

  /// 切换主题并持久化。
  Future<void> setMode(ThemeMode mode) async {
    _mode = mode;
    notifier.value = mode;
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = switch (mode) {
        ThemeMode.light => _kLight,
        ThemeMode.system => _kSystem,
        _ => _kDark,
      };
      await sp.setString(_kModeKey, raw);
    } catch (_) {}
  }
}

// ---------------------------------------------------------------------------
// 主题构建
// ---------------------------------------------------------------------------
/// 全局中文字体回退列表。
/// Web（PWA）端由 [CjkFontLoader] 从 CF 同源加载 simhei.woff2 注册为 SimHei；
/// 移动端（APK）有系统字体。这里列出的名字会被 canvaskit/引擎在缺字时按序尝试，
/// 保证中文不依赖 gstatic 第三方、也不打包进产物。
const List<String> kCjkFontFallback = [
  'SimHei',
  'Microsoft YaHei',
  'PingFang SC',
  'Noto Sans CJK SC',
  'Source Han Sans SC',
];


// Web 端禁用路由转场：CanvasKit 对新路由首帧光栅化存在空档，
// 转场动画会放大成可感知的白闪；原生端保留默认转场。
/// 无转场构建器：Web 端直切页面。
class _NoTransitionBuilder extends PageTransitionsBuilder {
  const _NoTransitionBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}

PageTransitionsTheme _pageTransitions() {
  return PageTransitionsTheme(
    builders: kIsWeb
        ? {for (final p in TargetPlatform.values) p: const _NoTransitionBuilder()}
        : const {
            TargetPlatform.android: ZoomPageTransitionsBuilder(),
            TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
          },
  );
}

ThemeData buildDarkTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    pageTransitionsTheme: _pageTransitions(),
    textTheme: base.textTheme.apply(fontFamilyFallback: kCjkFontFallback),
    scaffoldBackgroundColor: kBgDark,
    colorScheme: base.colorScheme.copyWith(
      primary: kPrimaryDark,
      surface: kSurfaceDark,
      onSurface: kTextDark,
      secondary: kPrimaryDark,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: kSurfaceDark,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: kTextDark,
        fontSize: 18,
        fontWeight: FontWeight.w600,
      ),
      iconTheme: IconThemeData(color: kTextDark),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: kSurfaceDark,
      indicatorColor: kPrimaryDark.withValues(alpha: 0.22),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: selected ? kPrimaryDark : kTextDimDark,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(color: selected ? kPrimaryDark : kTextDimDark);
      }),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kCardDark,
      hintStyle: const TextStyle(color: kTextDimDark),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: kBorderDark),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: kBorderDark),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: kPrimaryDark),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    ),
    cardTheme: CardThemeData(
      color: kCardDark,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: kBorderDark),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: kTextDimDark,
      textColor: kTextDark,
    ),
    dividerTheme: const DividerThemeData(color: kBorderDark, thickness: 1),
    dialogTheme: DialogThemeData(
      backgroundColor: kSurfaceDark,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titleTextStyle: const TextStyle(
          color: kTextDark, fontSize: 17, fontWeight: FontWeight.w600),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: kSurfaceDark,
      contentTextStyle: const TextStyle(color: kTextDark),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      behavior: SnackBarBehavior.floating,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: kSurfaceDark,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
    ),
    textSelectionTheme: const TextSelectionThemeData(cursorColor: kPrimaryDark),
  );
}

ThemeData buildLightTheme() {
  final base = ThemeData.light(useMaterial3: true);
  return base.copyWith(
    pageTransitionsTheme: _pageTransitions(),
    textTheme: base.textTheme.apply(fontFamilyFallback: kCjkFontFallback),
    scaffoldBackgroundColor: kBgLight,
    colorScheme: base.colorScheme.copyWith(
      primary: kPrimaryLight,
      surface: kSurfaceLight,
      onSurface: kTextLight,
      secondary: kPrimaryLight,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: kSurfaceLight,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: kTextLight,
        fontSize: 18,
        fontWeight: FontWeight.w600,
      ),
      iconTheme: IconThemeData(color: kTextLight),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: kSurfaceLight,
      indicatorColor: kPrimaryLight.withValues(alpha: 0.16),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: selected ? kPrimaryLight : kTextDimLight,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(color: selected ? kPrimaryLight : kTextDimLight);
      }),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kCardLight,
      hintStyle: const TextStyle(color: kTextDimLight),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: kBorderLight),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: kBorderLight),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: kPrimaryLight),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    ),
    cardTheme: CardThemeData(
      color: kCardLight,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: kBorderLight),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: kTextDimLight,
      textColor: kTextLight,
    ),
    dividerTheme: const DividerThemeData(color: kBorderLight, thickness: 1),
    dialogTheme: DialogThemeData(
      backgroundColor: kSurfaceLight,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titleTextStyle: const TextStyle(
          color: kTextLight, fontSize: 17, fontWeight: FontWeight.w600),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: kSurfaceLight,
      contentTextStyle: const TextStyle(color: kTextLight),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      behavior: SnackBarBehavior.floating,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: kSurfaceLight,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
    ),
    textSelectionTheme: const TextSelectionThemeData(cursorColor: kPrimaryLight),
  );
}
