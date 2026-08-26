/// TDesign 全局主题令牌：把组件库配色映射到应用现有 k* 色板。
/// - 暗色模式：整体覆盖背景/容器/品牌/语义色/文字/分隔线，消除白卡黑字割裂感；
/// - 浅色模式：沿用官方默认主题（视觉已验证可接受），仅对齐品牌主色。
///
//! 构建依赖注意：tdesign_flutter 0.2.7 尚未适配 Flutter 3.44+（其
//! lib/src/components/icon/td_icons.dart 继承了已 final 的 IconData），
//! 需对本机 pub cache 打本地补丁后方可编译（见 feat/mobile-tdesign-ui 分支）。
//! 正式采纳该 UI 库时应 fork 上游修复后改为 git 依赖。
library;

import 'package:flutter/material.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import 'theme.dart';

bool _isDarkMode() => identical(kBg, kBgDark);

/// 按当前亮度返回定制好的 TDesign 令牌。
TDThemeData moldTdTheme() {
  final TDThemeData base = TDThemeData.defaultData();
  if (!_isDarkMode()) {
    // 浅色：官方默认即可，仅把品牌主色对齐应用主蓝
    return base.copyWithTDThemeData('mold-light', colorMap: <String, Color>{
      // 实心品牌按钮的反色文字恒为白色（不随 whiteColor1 映射漂移）
      'textColorAnti': const Color(0xFFFFFFFF),
      'brandNormalColor': kPrimary,
      'brandHoverColor': kPrimary,
      'brandActiveColor': kPrimary,
      'brandFocusColor': kPrimary,
    });
  }
  Color soft(Color c, double a) => c.withValues(alpha: a);
  return base.copyWithTDThemeData('mold-dark', colorMap: <String, Color>{
    // 实心品牌按钮的反色文字恒为白色（whiteColor1 已映射为卡片色）
    'textColorAnti': const Color(0xFFFFFFFF),
    // 背景/容器：对齐应用卡片体系
    'bgColorPage': kBg,
    'bgColorContainer': kCard,
    'bgColorSecondaryContainer': kSurface,
    'bgColorContainerHover': kSurface,
    'bgColorContainerActive': kCard,
    // 注：不映射 whiteColor1 —— Toast 文字/图标等“反色内容”依赖它保持浅色
    // 品牌 → 应用主色
    'brandNormalColor': kPrimary,
    'brandHoverColor': kPrimary,
    'brandActiveColor': kPrimary,
    'brandFocusColor': kPrimary,
    'brandDisabledColor': soft(kPrimary, 0.35),
    'brandLightColor': soft(kPrimary, 0.16),
    'brandColorLightHover': soft(kPrimary, 0.24),
    // 语义色 → 应用语义色
    'successNormalColor': kOk,
    'successLightColor': soft(kOk, 0.18),
    'warningNormalColor': kWarn,
    'warningLightColor': soft(kWarn, 0.18),
    'errorNormalColor': kDanger,
    'errorLightColor': soft(kDanger, 0.16),
    // 文字：暗色下改浅色系
    'fontGyColor1': kText,
    'fontGyColor2': kTextDim,
    'fontGyColor3': kTextDim,
    'fontGyColor4': kTextDim,
    // 分隔线/中性面
    'grayColor1': kSurface,
    'grayColor2': kBorder,
    'grayColor3': kBorder,
  });
}

/// 包裹 TDesign 主题，用于 MaterialApp.builder（全局生效）或单页面包裹。
/// 必须传 systemData：否则 TDTheme 会新建一份默认【亮色】 ThemeData 包裹子树，
/// 把 MaterialApp 的暗色主题整个覆盖掉（Material 卡片/弹层/输入框全变白）。
Widget withMoldTdTheme(BuildContext context, Widget? child) {
  return TDTheme(
    data: moldTdTheme(),
    systemData: Theme.of(context),
    child: child ?? const SizedBox.shrink(),
  );
}
