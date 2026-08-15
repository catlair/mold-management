/// 规格输入字段：对齐 PC 端 SpecInput.vue。
/// 点击输入框弹出公差虚拟键盘（保持打开持续输入），输入即归一
/// （显示「将保存为」预览 + 警告）。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
  /// 键盘顶部显示的当前值。
  final _displayValue = ValueNotifier<String>('');
  late String _value;
  bool _keyboardOpen = false;

  @override
  void initState() {
    super.initState();
    _value = widget.fieldState.value ?? widget.placeholder ?? '';
    _displayValue.value = _value;
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _displayValue.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus) {
      // readOnly TextField 聚焦时仍可能拉起系统键盘，主动隐藏
      SystemChannels.textInput.invokeMethod('TextInput.hide');
    }
  }

  ParsedSpec get _parsed => parseSpecText(_value);

  void _setValue(String v) {
    setState(() => _value = v);
    _displayValue.value = v;
    widget.fieldState.didChange(v);
    widget.onChanged?.call(v);
  }

  /// 打开虚拟键盘（保持打开直到完成/关闭）。
  Future<void> _openKeyboard() async {
    if (_keyboardOpen) return;
    _keyboardOpen = true;
    SystemChannels.textInput.invokeMethod('TextInput.hide');
    final done = await showToleranceKeyboard(
      context,
      displayValue: _displayValue,
      quickKeys: widget.quickKeys,
      onInsert: _insert,
      onBackspace: _backspace,
      onClear: () => _setValue(''),
    );
    _keyboardOpen = false;
    if (!mounted) return;
    if (done == true) {
      _finish();
    }
    _focusNode.unfocus();
  }

  /// 在末尾插入一段文本。
  void _insert(String text) {
    _setValue('$_value$text');
  }

  /// 退格：删除末尾一个字符。
  void _backspace() {
    if (_value.isEmpty) return;
    _setValue(_value.substring(0, _value.length - 1));
  }

  /// 完成：把输入统一为规范显示值。
  void _finish() {
    final normalized = parseSpecText(_value).display;
    if (normalized.isNotEmpty && normalized != _value) {
      _setValue(normalized);
    }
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
          controller: TextEditingController(text: _value)
            ..selection = TextSelection.collapsed(offset: _value.length),
          style: const TextStyle(color: kText, fontSize: 15),
          readOnly: true, // 由虚拟键盘驱动，避免弹出系统键盘
          showCursor: true,
          onTap: _openKeyboard,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            errorText: error,
          ),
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
    final raw = _value;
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
