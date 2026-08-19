/// 大字模式：全局字号缩放控制器，供眼神不便的用户放大界面文字。
/// 与 [ThemeController] 同模式：单例 + ValueNotifier + shared_preferences 持久化，
/// 由 main.dart 监听后包裹 MediaQuery 统一缩放整棵组件树，所有页面自动生效。
library;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 字号档位。factor 为相对系统基准的缩放倍数（1.0 = 标准）。
enum FontSizeTier {
  standard('standard', '标准', 1.0),
  large('large', '大', 1.25),
  xLarge('xlarge', '特大', 1.5);

  const FontSizeTier(this.key, this.label, this.factor);
  final String key;
  final String label;
  final double factor;

  static FontSizeTier fromKey(String? raw) {
    return FontSizeTier.values.firstWhere(
      (t) => t.key == raw,
      orElse: () => FontSizeTier.standard,
    );
  }
}

class FontSizeController {
  FontSizeController._();
  static final FontSizeController instance = FontSizeController._();

  static const String _kKey = 'font_size_tier';

  FontSizeTier _tier = FontSizeTier.standard;
  FontSizeTier get tier => _tier;

  /// 当前缩放倍数（如 1.25 = 放大 25%）。
  double get factor => _tier.factor;

  final ValueNotifier<FontSizeTier> notifier =
      ValueNotifier<FontSizeTier>(FontSizeTier.standard);

  /// 从本地偏好恢复上次选择。
  Future<void> load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_kKey);
      _tier = FontSizeTier.fromKey(raw);
      notifier.value = _tier;
    } catch (_) {
      // 读取失败保持标准
    }
  }

  /// 切换字号档位并持久化。
  Future<void> setTier(FontSizeTier tier) async {
    _tier = tier;
    notifier.value = tier;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kKey, tier.key);
    } catch (_) {}
  }
}
