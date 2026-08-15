/// 规格输入字段：对齐 PC 端 SpecInput.vue。
///
/// 双 TextField 方案（彻底规避 readOnly 焦点污染）：
///  - 虚拟键盘模式：用 [key] 独立的 readOnly TextField，点击弹公差虚拟键盘。
///  - 系统键盘模式：用另一个 [key] 的普通 TextField（全新 FocusNode），
///    挂载后 requestFocus 必然建立输入连接并弹出系统键盘。
///  - 系统模式下输入框尾部有「±」按钮，可随时切回虚拟键盘模式。
///  - 虚拟键盘输入插入光标位置；完成时输入即归一（实时预览+警告）。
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
  /// 虚拟键盘模式（readOnly TextField）使用的焦点节点。
  final _virtualFocus = FocusNode();
  /// 系统键盘模式（普通 TextField）使用的焦点节点。
  final _systemFocus = FocusNode();
  late final TextEditingController _controller;
  final _displayValue = ValueNotifier<String>('');
  bool _keyboardOpen = false;

  /// false = 虚拟键盘模式；true = 系统键盘模式。
  bool _systemMode = false;

  @override
  void initState() {
    super.initState();
    final init = widget.fieldState.value ?? widget.placeholder ?? '';
    _controller = TextEditingController(text: init);
    _displayValue.value = init;
    _controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _virtualFocus.dispose();
    _systemFocus.dispose();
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
    if (_keyboardOpen || _systemMode) return;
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
      case ToleranceKeyboardExit.useSystem:
        _switchToSystemMode();
      case ToleranceKeyboardExit.cancel:
      case null:
        break;
    }
  }

  /// 切换到系统键盘模式：渲染全新的普通 TextField（从未被 readOnly 污染），
  /// 挂载后请求焦点必然建立输入连接并弹出系统键盘。
  void _switchToSystemMode() {
    if (!mounted) return;
    setState(() => _systemMode = true);
    // 等待新 TextField 挂载完成后再请求焦点。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _requestSystemFocus();
      // 兜底：底部弹窗关闭动画期间焦点系统可能未就绪。
      Future<void>.delayed(const Duration(milliseconds: 180), () {
        if (!mounted || !_systemMode) return;
        _requestSystemFocus();
      });
    });
  }

  /// 请求焦点并强制唤起系统键盘。
  void _requestSystemFocus() {
    _systemFocus.requestFocus();
    // 强制唤起系统键盘（底层通道，兼容各 Flutter 版本）。
    SystemChannels.textInput.invokeMethod('TextInput.show');
  }

  /// 切回虚拟键盘模式并弹出。
  void _switchToVirtualMode() {
    _systemFocus.unfocus();
    setState(() => _systemMode = false);
    _openKeyboard();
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

  /// 退格：删除光标前一个字符（有选区则删除选区）。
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

  @override
  Widget build(BuildContext context) {
    final error = widget.fieldState.errorText;
    final parsed = _parsed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _systemMode ? _systemField(error) : _virtualField(error),
        // 信息区：解析预览 / 警告 / 文本提示
        SizedBox(
          height: 24,
          child: _infoLine(parsed),
        ),
      ],
    );
  }

  /// 虚拟键盘模式：readOnly TextField，点击弹公差虚拟键盘。
  Widget _virtualField(String? error) {
    return TextField(
      key: ValueKey('virtual-${widget.label}-$_systemMode'),
      focusNode: _virtualFocus,
      controller: _controller,
      style: const TextStyle(color: kText, fontSize: 15),
      readOnly: true,
      onTap: _openKeyboard,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        errorText: error,
      ),
    );
  }

  /// 系统键盘模式：普通 TextField，可自由输入任意内容。
  Widget _systemField(String? error) {
    return TextField(
      key: ValueKey('system-${widget.label}-$_systemMode'),
      focusNode: _systemFocus,
      controller: _controller,
      style: const TextStyle(color: kText, fontSize: 15),
      textInputAction: TextInputAction.done,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        errorText: error,
        suffixIcon: IconButton(
          tooltip: '公差键盘',
          icon: const Text('±',
              style: TextStyle(
                  color: kPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          onPressed: _switchToVirtualMode,
        ),
      ),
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
