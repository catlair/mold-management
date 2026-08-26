/// 离线感知的录入/新增按钮（B1 只读缓存）。
/// 监听在线状态：离线时置灰并提示「当前离线，仅可浏览」，防止误操作。
/// 样式对齐 TDesign 主色胶囊按钮；自绘实现（Padding 驱动尺寸），
/// 大字模式下随文字缩放，不会被固定高度/宽度裁剪。
library;

import 'package:flutter/material.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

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
          return _Pill(
            onTap: onTap,
            online: online,
            icon: icon,
            label: online ? label : '离线',
          );
        }
        return _Circle(onTap: onTap, online: online, icon: icon);
      },
    );
  }

  VoidCallback _offlineTip(BuildContext context) {
    return () {
      TDToast.showText('当前离线，仅可浏览', context: context);
    };
  }
}

/// 胶囊形扩展按钮：尺寸由内容 + 内边距决定。
class _Pill extends StatelessWidget {
  final VoidCallback onTap;
  final bool online;
  final IconData icon;
  final String label;

  const _Pill({
    required this.onTap,
    required this.online,
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          color: online ? kPrimary : kSurface,
          borderRadius: BorderRadius.circular(28),
          border: online ? null : Border.all(color: kBorder),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(28),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon,
                    size: 20, color: online ? kCardLight : kTextDim),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: online ? kCardLight : kText,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 圆形图标按钮。
class _Circle extends StatelessWidget {
  final VoidCallback onTap;
  final bool online;
  final IconData icon;

  const _Circle({required this.onTap, required this.online, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Ink(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: online ? kPrimary : kSurface,
          shape: BoxShape.circle,
          border: online ? null : Border.all(color: kBorder),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Icon(icon, size: 22, color: online ? kCardLight : kTextDim),
        ),
      ),
    );
  }
}
