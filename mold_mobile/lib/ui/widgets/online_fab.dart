/// 离线感知的录入/新增按钮（B1 只读缓存）。
/// 监听在线状态：离线时置灰并提示「当前离线，仅可浏览」，防止误操作。
library;

import 'package:flutter/material.dart';

import '../../services/connectivity_service.dart';
import '../theme.dart';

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
          return FloatingActionButton.extended(
            onPressed: onTap,
            backgroundColor: online ? kPrimary : kTextDim.withValues(alpha: 0.4),
            foregroundColor: Colors.white,
            icon: Icon(icon),
            label: Text(online ? label : '离线'),
          );
        }
        return FloatingActionButton(
          onPressed: onTap,
          backgroundColor: online ? kPrimary : kTextDim.withValues(alpha: 0.4),
          foregroundColor: Colors.white,
          child: Icon(icon),
        );
      },
    );
  }

  VoidCallback _offlineTip(BuildContext context) {
    return () {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('当前离线，仅可浏览')));
    };
  }
}
