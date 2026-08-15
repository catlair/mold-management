/// 公差输入虚拟键盘（对齐 PC 端 ToleranceKeyboard.vue）。
/// 数字网格 + 快捷公差符号 + 退格/清空/完成，底部弹出。
library;

import 'package:flutter/material.dart';

import '../theme.dart';

/// 常用公差快捷符号（对齐 PC 端 DEFAULT_TOLERANCE_QUICK_KEYS）。
const List<String> kDefaultToleranceQuickKeys = [
  '+', '-', '±', '/', '~', '×', '=', 'W', 'Φ', '介', '介厚', '垫', '束', '割尾',
];

const List<String> kNumberKeys = ['7', '8', '9', '4', '5', '6', '1', '2', '3', '0', '00', '.'];

/// 公差虚拟键盘输入结果。
class ToleranceKeyboardResult {
  final String? insert;
  final bool backspace;
  final bool clear;
  final bool done;
  const ToleranceKeyboardResult._({
    this.insert,
    this.backspace = false,
    this.clear = false,
    this.done = false,
  });

  static ToleranceKeyboardResult none() =>
      const ToleranceKeyboardResult._();
  static ToleranceKeyboardResult inserted(String s) =>
      ToleranceKeyboardResult._(insert: s);
  static const backspaceResult =
      ToleranceKeyboardResult._(backspace: true);
  static const clearResult = ToleranceKeyboardResult._(clear: true);
  static const doneResult = ToleranceKeyboardResult._(done: true);
}

/// 弹出自公输入虚拟键盘，返回用户操作结果。
/// 返回 null 表示直接关闭（取消）。
Future<ToleranceKeyboardResult?> showToleranceKeyboard(
  BuildContext context, {
  List<String> quickKeys = kDefaultToleranceQuickKeys,
}) {
  return showModalBottomSheet<ToleranceKeyboardResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: kSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => _ToleranceKeyboard(quickKeys: quickKeys),
  );
}

class _ToleranceKeyboard extends StatefulWidget {
  final List<String> quickKeys;
  const _ToleranceKeyboard({required this.quickKeys});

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
            Row(
              children: [
                const Expanded(
                  child: Text('公差输入',
                      style: TextStyle(
                          color: kText,
                          fontSize: 15,
                          fontWeight: FontWeight.w600)),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: kTextDim),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const Divider(color: kBorder, height: 1),
            const SizedBox(height: 10),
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
                    onTap: () => Navigator.of(context)
                        .pop(ToleranceKeyboardResult.backspaceResult),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: _actionKey(
                    label: '清空',
                    onTap: () => Navigator.of(context)
                        .pop(ToleranceKeyboardResult.clearResult),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  flex: 2,
                  child: _actionKey(
                    label: '完成',
                    onTap: () => Navigator.of(context)
                        .pop(ToleranceKeyboardResult.doneResult),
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
        onTap: () =>
            Navigator.of(context).pop(ToleranceKeyboardResult.inserted(text)),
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
