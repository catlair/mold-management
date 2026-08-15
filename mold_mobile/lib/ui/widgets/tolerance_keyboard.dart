/// 公差输入虚拟键盘（对齐 PC 端 ToleranceKeyboard.vue）。
/// 底部弹出，按键通过回调实时反馈，键盘保持打开持续输入，
/// 直到点击「完成」或「关闭」才关闭（避免反复弹窗）。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme.dart';

/// 常用公差快捷符号（对齐 PC 端 DEFAULT_TOLERANCE_QUICK_KEYS）。
const List<String> kDefaultToleranceQuickKeys = [
  '+', '-', '±', '/', '~', '×', '=', 'W', 'Φ', '介', '介厚', '垫', '束', '割尾',
];

const List<String> kNumberKeys = [
  '7', '8', '9', '4', '5', '6', '1', '2', '3', '0', '00', '.',
];

/// 虚拟键盘关闭时的返回类型。
enum ToleranceKeyboardExit { done, useSystem, cancel }

/// 弹出公差虚拟键盘。
///
/// [displayValue] 当前输入值（键盘顶部实时显示）。
/// 按键通过 [onInsert]/[onBackspace]/[onClear] 回调反馈，不关闭键盘。
/// 点击「完成」返回 done，「切换系统键盘」返回 useSystem，「关闭」返回 cancel。
Future<ToleranceKeyboardExit?> showToleranceKeyboard(
  BuildContext context, {
  required ValueListenable<String> displayValue,
  required void Function(String text) onInsert,
  required VoidCallback onBackspace,
  required VoidCallback onClear,
  List<String> quickKeys = kDefaultToleranceQuickKeys,
}) {
  return showModalBottomSheet<ToleranceKeyboardExit>(
    context: context,
    isScrollControlled: true,
    backgroundColor: kSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => _ToleranceKeyboard(
      displayValue: displayValue,
      onInsert: onInsert,
      onBackspace: onBackspace,
      onClear: onClear,
      quickKeys: quickKeys,
    ),
  );
}

class _ToleranceKeyboard extends StatefulWidget {
  final ValueListenable<String> displayValue;
  final void Function(String text) onInsert;
  final VoidCallback onBackspace;
  final VoidCallback onClear;
  final List<String> quickKeys;

  const _ToleranceKeyboard({
    required this.displayValue,
    required this.onInsert,
    required this.onBackspace,
    required this.onClear,
    required this.quickKeys,
  });

  @override
  State<_ToleranceKeyboard> createState() => _ToleranceKeyboardState();
}

class _ToleranceKeyboardState extends State<_ToleranceKeyboard> {
  @override
  Widget build(BuildContext context) {
    final quickKeys = widget.quickKeys;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 顶部：标题 + 当前输入值预览 + 关闭
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  const Text('公差输入',
                      style: TextStyle(
                          color: kText,
                          fontSize: 15,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 3,
                    child: ValueListenableBuilder<String>(
                      valueListenable: widget.displayValue,
                      builder: (_, value, __) => Text(
                        value.isEmpty ? '（空）' : value,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          color: value.isEmpty ? kTextDim : kText,
                          fontSize: 14,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  // 切换系统键盘（独立显眼入口）
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: kPrimary,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => Navigator.of(context)
                        .pop(ToleranceKeyboardExit.useSystem),
                    icon: const Icon(Icons.keyboard_outlined, size: 18),
                    label: const Text('系统键盘',
                        style: TextStyle(fontSize: 13)),
                  ),
                  const SizedBox(width: 2),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, color: kTextDim, size: 20),
                    onPressed: () =>
                        Navigator.of(context).pop(ToleranceKeyboardExit.cancel),
                  ),
                ],
              ),
            ),
            const Divider(color: kBorder, height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 数字网格
                Expanded(
                  flex: 3,
                  child: GridView.count(
                    crossAxisCount: 3,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                    childAspectRatio: 1.6,
                    children: kNumberKeys
                        .map((k) => _key(k, isNumber: true))
                        .toList(),
                  ),
                ),
                const SizedBox(width: 9),
                // 快捷符号网格
                Expanded(
                  flex: 5,
                  child: GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 4,
                      mainAxisSpacing: 6,
                      crossAxisSpacing: 6,
                      mainAxisExtent: 36,
                    ),
                    itemCount: quickKeys.length,
                    itemBuilder: (_, i) => _key(quickKeys[i]),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // 操作区
            Row(
              children: [
                Expanded(
                  child: _actionKey(
                    label: '退格',
                    icon: Icons.backspace_outlined,
                    onTap: widget.onBackspace,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: _actionKey(
                    label: '清空',
                    onTap: widget.onClear,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  flex: 2,
                  child: _actionKey(
                    label: '系统键盘',
                    icon: Icons.keyboard_outlined,
                    onTap: () => Navigator.of(context)
                        .pop(ToleranceKeyboardExit.useSystem),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: _actionKey(
                    label: '完成',
                    onTap: () =>
                        Navigator.of(context).pop(ToleranceKeyboardExit.done),
                    primary: true,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _key(String text, {bool isNumber = false}) {
    return Material(
      color: kSurface,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => widget.onInsert(text),
        child: Center(
          child: Text(
            text,
            style: TextStyle(
              color: kText,
              fontSize: isNumber ? 16 : 13.5,
              fontWeight: isNumber ? FontWeight.w500 : FontWeight.normal,
            ),
          ),
        ),
      ),
    );
  }

  Widget _actionKey({
    required String label,
    IconData? icon,
    VoidCallback? onTap,
    bool primary = false,
  }) {
    return Material(
      color: primary ? kPrimary : kSurface,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, color: primary ? Colors.white : kText, size: 18),
                const SizedBox(width: 4),
              ],
              Text(label,
                  style: TextStyle(
                      color: primary ? Colors.white : kText, fontSize: 14)),
            ],
          ),
        ),
      ),
    );
  }
}
