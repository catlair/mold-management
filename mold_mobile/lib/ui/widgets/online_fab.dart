/// 离线感知的录入/新增按钮（B1 只读缓存）。
/// 监听在线状态：离线时置灰并提示「当前离线，仅可浏览」，防止误操作。
library;

import 'package:flutter/material.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import '../../services/connectivity_service.dart';

class OnlineFab extends StatelessWidget {
  final VoidCallback onPressed;
  final IconData icon;
  final String label;
  final bool extended;

  const OnlineFab({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.label,
    this.extended = true,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ConnectivityService.instance.onlineNotifier,
      builder: (context, online, _) {
        final onTap = online ? onPressed : _offlineTip(context);
        if (extended) {
          return TDButton(
            text: online ? label : '离线',
            icon: icon,
            type: TDButtonType.fill,
            theme: online ? TDButtonTheme.primary : TDButtonTheme.defaultTheme,
            size: TDButtonSize.large,
            shape: TDButtonShape.round,
            onTap: onTap,
          );
        }
        return TDButton(
          icon: icon,
          type: TDButtonType.fill,
          theme: online ? TDButtonTheme.primary : TDButtonTheme.defaultTheme,
          size: TDButtonSize.large,
          shape: TDButtonShape.circle,
          onTap: onTap,
        );
      },
    );
  }

  VoidCallback _offlineTip(BuildContext context) {
    return () {
      TDToast.showText('当前离线，仅可浏览', context: context);
    };
  }
}
