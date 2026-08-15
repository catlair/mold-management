/// 规格输入字段：对齐 PC 端 SpecInput.vue。
/// 支持「虚拟键盘 + 系统键盘」双模式：
///  - 输入框为真实可编辑 TextField（系统键盘可用，可输入任意内容）。
///  - 点击输入框弹出公差虚拟键盘（辅助输入公差符号），可随时切换到系统键盘。
///  - 虚拟键盘的输入插入到光标位置，而非末尾追加。
///  - 输入即归一（实时预览「将保存为」规范值 + 警告）。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../utils/spec_normalize.dart';
import '../theme.dart';
import 'tolerance_keyboard.dart';

class SpecInputField extends FormField<String> {
  SpecInputField({
    super.key,
    required this.label,
    this.hint,
    this.placeholder,
    this.quickKeys = kDefaultToleranceQuickKeys,
    super.validator,
    super.initialValue,
    this.onChanged,
  }) : super(
          builder: (state) => _SpecInputFieldWidget(
            fieldState: state,
            label: label,
            hint: hint,
            placeholder: placeholder,
            quickKeys: quickKeys,
            onChanged: onChanged,
          ),
        );

  final String label;
  final String? hint;
  final String? placeholder;
  final List<String> quickKeys;
  final ValueChanged<String>? onChanged;
}

class _SpecInputFieldWidget extends StatefulWidget {
  final FormFieldState<String> fieldState;
  final String label;
  final String? hint;
  final String? placeholder;
  final List<String> quickKeys;
  final ValueChanged<String>? onChanged;

  const _SpecInputFieldWidget({
    required this.fieldState,
    required this.label,
    required this.hint,
    required this.placeholder,
    required this.quickKeys,
    required this.onChanged,
  });

  @override
  State<_SpecInputFieldWidget> createState() => _SpecInputFieldWidgetState();
}

class _SpecInputFieldWidgetState extends State<_SpecInputFieldWidget> {
  final _focusNode = FocusNode();
  late final TextEditingController _controller;
  /// 虚拟键盘顶部实时显示的值。
  final _displayValue = ValueNotifier<String>('');
  bool _keyboardOpen = false;

  @override
  void initState() {
    super.initState();
    final init = widget.fieldState.value ?? widget.placeholder ?? '';
    _controller = TextEditingController(text: init);
    _displayValue.value = init;
    // 系统键盘输入时同步外部值
    _controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _focusNode.dispose();
    _displayValue.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final v = _controller.text;
    _displayValue.value = v;
    widget.fieldState.didChange(v);
    widget.onChanged?.call(v);
  }

  ParsedSpec get _parsed => parseSpecText(_controller.text);

  /// 打开公差虚拟键盘。
  Future<void> _openKeyboard() async {
    if (_keyboardOpen) return;
    _keyboardOpen = true;
    final exit = await showToleranceKeyboard(
      context,
      displayValue: _displayValue,
      quickKeys: widget.quickKeys,
      onInsert: _insertAtCursor,
      onBackspace: _backspace,
      onClear: () => _controller.clear(),
    );
    _keyboardOpen = false;
    if (!mounted) return;
    switch (exit) {
      case ToleranceKeyboardExit.done:
        _finish();
        _focusNode.unfocus();
      case ToleranceKeyboardExit.useSystem:
        // 切换到系统键盘：聚焦输入框以弹出系统键盘
        _focusForSystemInput();
      case ToleranceKeyboardExit.cancel:
      case null:
        break;
    }
  }

  /// 在光标处插入文本（含选区替换），随后光标移到插入内容之后。
  void _insertAtCursor(String text) {
    final sel = _controller.selection;
    final start = sel.isValid ? sel.start : _controller.text.length;
    final end = sel.isValid ? sel.end : _controller.text.length;
    final value = _controller.text;
    final next =
        '${value.substring(0, start)}$text${value.substring(end)}';
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
  }

  /// 退格：删除光标前一个字符。
  void _backspace() {
    final sel = _controller.selection;
    final text = _controller.text;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    if (start == end) {
      if (start == 0) return;
      _controller.value = TextEditingValue(
        text: '${text.substring(0, start - 1)}${text.substring(end)}',
        selection: TextSelection.collapsed(offset: start - 1),
      );
    } else {
      _controller.value = TextEditingValue(
        text: '${text.substring(0, start)}${text.substring(end)}',
        selection: TextSelection.collapsed(offset: start),
      );
    }
  }

  /// 完成：把输入统一为规范显示值。
  void _finish() {
    final normalized = parseSpecText(_controller.text).display;
    if (normalized.isNotEmpty && normalized != _controller.text) {
      _controller.text = normalized;
      _controller.selection =
          TextSelection.collapsed(offset: normalized.length);
    }
  }

  /// 光标定位后若输入框尚未聚焦，则聚焦以弹出系统键盘。
  void _focusForSystemInput() {
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.fieldState.errorText;
    final parsed = _parsed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          focusNode: _focusNode,
          controller: _controller,
          style: const TextStyle(color: kText, fontSize: 15),
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            errorText: error,
          ),
          // 聚焦时优先弹虚拟键盘，但系统键盘仍可用（由 switch 控制）
          onTap: () {
            // 延迟一帧，确保系统键盘起来后再隐藏，避免闪烁
            Future<void>.delayed(
                const Duration(milliseconds: 50), _openKeyboard);
          },
        ),
        // 信息区：解析预览 / 警告 / 文本提示
        SizedBox(
          height: 24,
          child: _infoLine(parsed),
        ),
      ],
    );
  }

  Widget _infoLine(ParsedSpec parsed) {
    final raw = _controller.text;
    if (parsed.warning != null) {
      return Row(
        children: [
          const Icon(Icons.warning_amber_rounded, color: kWarn, size: 14),
          const SizedBox(width: 4),
          Expanded(
            child: Text(parsed.warning!,
                style: const TextStyle(color: kWarn, fontSize: 12),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      );
    }
    if (parsed.kind == SpecKind.text && raw.trim().isNotEmpty) {
      return const Align(
        alignment: Alignment.centerLeft,
        child: Text('将以原文保存（未识别为尺寸/公差格式）',
            style: TextStyle(color: kTextDim, fontSize: 12)),
      );
    }
    if (parsed.display.isNotEmpty && raw.trim() != parsed.display) {
      return Row(
        children: [
          const Text('将保存为',
              style: TextStyle(color: kTextDim, fontSize: 12)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(parsed.display,
                style: const TextStyle(
                    color: kPrimary, fontSize: 12, fontWeight: FontWeight.w600),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      );
    }
    return const SizedBox.shrink();
  }
}
