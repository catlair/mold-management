/// 规格输入字段：对齐 PC 端 SpecInput.vue。
/// 点击输入框弹出公差虚拟键盘，输入即归一（显示「将保存为」预览 + 警告）。
library;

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
  late String _value;
  late int _cursor;

  @override
  void initState() {
    super.initState();
    _value = widget.fieldState.value ?? widget.placeholder ?? '';
    _cursor = _value.length;
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus) {
      // 聚焦时隐藏系统键盘并弹出公差虚拟键盘
      SystemChannels.textInput.invokeMethod('TextInput.hide');
      _openKeyboard();
    }
  }

  ParsedSpec get _parsed => parseSpecText(_value);

  /// 插入/退格/清空/完成后的值更新。
  void _apply(ToleranceKeyboardResult result, String oldValue) {
    if (result.insert != null) {
      final start = _cursor.clamp(0, oldValue.length);
      final text = result.insert!;
      final next = '${oldValue.substring(0, start)}$text${oldValue.substring(start)}';
      _cursor = start + text.length;
      _setValue(next);
    } else if (result.backspace) {
      var start = _cursor.clamp(0, oldValue.length);
      if (start > 0) {
        final next =
            '${oldValue.substring(0, start - 1)}${oldValue.substring(start)}';
        start -= 1;
        _cursor = start;
        _setValue(next);
      }
    } else if (result.clear) {
      _cursor = 0;
      _setValue('');
    } else if (result.done) {
      _finish();
    }
  }

  void _setValue(String v) {
    setState(() => _value = v);
    widget.fieldState.didChange(v);
    widget.onChanged?.call(v);
  }

  /// 完成：把输入统一为规范显示值。
  void _finish() {
    final normalized = parseSpecText(_value).display;
    if (normalized.isNotEmpty && normalized != _value) {
      _cursor = normalized.length;
      _setValue(normalized);
    }
  }

  Future<void> _openKeyboard() async {
    final result = await showToleranceKeyboard(
      context,
      quickKeys: widget.quickKeys,
    );
    if (!mounted) return;
    if (result == null) {
      // 关闭但不完成
      return;
    }
    final oldValue = _value;
    _apply(result, oldValue);
    if (result.done) {
      _focusNode.unfocus();
    } else {
      // 持续编辑：重新唤起键盘
      _openKeyboard();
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
            ..selection = TextSelection.collapsed(offset: _cursor),
          style: const TextStyle(color: kText, fontSize: 15),
          readOnly: true, // 由虚拟键盘驱动，避免弹出系统键盘
          showCursor: true,
          onTap: _onFieldTap,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            errorText: error,
          ),
        ),
        // 信息区：解析预览 / 警告 / 文本提示（固定高度对齐）
        SizedBox(
          height: 24,
          child: _infoLine(parsed),
        ),
      ],
    );
  }

  void _onFieldTap() {
    // 已聚焦则直接打开键盘
    if (!_focusNode.hasFocus) {
      _focusNode.requestFocus();
    } else {
      _openKeyboard();
    }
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
