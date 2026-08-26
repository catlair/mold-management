/// 应用统一软色标签 / 胶囊按钮。
/// 自绘实现（Container+Text），不依赖 TDTag 令牌：暗色/浅色、大字模式下
/// 表现一致，避免 TDTag 实心填充刺眼与固定尺寸裁字问题。
library;

import 'package:flutter/material.dart';

import '../theme.dart';

/// 软色标签：语义色 16% 底 + 同色文字。
class AppTag extends StatelessWidget {
  final String text;
  final Color color;
  final double fontSize;
  final FontWeight fontWeight;

  const AppTag(
    this.text, {
    super.key,
    required this.color,
    this.fontSize = 12,
    this.fontWeight = FontWeight.w500,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: fontSize,
          color: color,
          fontWeight: fontWeight,
        ),
      ),
    );
  }
}

/// 主色胶囊按钮：尺寸由内容+内边距决定，随大字模式缩放不裁字。
class AppPillButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  /// null = 禁用态（置灰不可点）
  final VoidCallback? onTap;
  final bool busy;

  const AppPillButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          color: enabled ? kPrimary : kSurface,
          borderRadius: BorderRadius.circular(24),
          border: enabled ? null : Border.all(color: kBorder),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: kCardLight),
                  )
                else if (icon != null)
                  Icon(icon, size: 18, color: enabled ? kCardLight : kTextDim),
                SizedBox(width: icon != null || busy ? 6 : 0),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: enabled ? kCardLight : kTextDim,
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
