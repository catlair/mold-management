/// 规格输入字段：对齐 PC 端 SpecInput.vue。
///
/// 双模式设计（避免双键盘叠加）：
///  - 默认「虚拟键盘模式」：输入框 readOnly，点击弹公差虚拟键盘，
///    系统键盘不会弹出，切换按钮不会被遮挡。
///  - 点击虚拟键盘的「系统键盘」→ 切换为「系统模式」：输入框可编辑，
///    系统键盘自由输入任意内容。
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
  final _focusNode = FocusNode();
  late final TextEditingController _controller;
  final _displayValue = ValueNotifier<String>('');
  bool _keyboardOpen = false;

  /// false = 虚拟键盘模式（readOnly）；true = 系统键盘模式。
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
        // 切到系统键盘：解除 readOnly 并聚焦弹出系统键盘
        _switchToSystemMode();
      case ToleranceKeyboardExit.cancel:
      case null:
        break;
    }
  }

  void _switchToSystemMode() {
    if (!mounted) return;
    // 关键：先解除焦点。readOnly 的输入框点击时已获得焦点，
    // 若不解焦直接 requestFocus 是 no-op（焦点已在节点上），系统键盘不会弹出。
    _focusNode.unfocus();
    setState(() => _systemMode = true);
    // 等待本帧重建完成（readOnly 变为 false）且焦点释放后，重新请求焦点，
    // 触发完整 focus 流程并弹出系统键盘。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _requestSystemFocus();
      // 兜底：底部弹窗关闭动画期间焦点系统可能未就绪，延迟再次请求。
      Future<void>.delayed(const Duration(milliseconds: 180), () {
        if (!mounted || !_systemMode) return;
        _requestSystemFocus();
      });
    });
  }

  /// 请求焦点并强制唤起系统键盘。
  void _requestSystemFocus() {
    _focusNode.requestFocus();
    // 强制唤起系统键盘（底层通道，兼容各 Flutter 版本）。
    // 即使 focus 时序异常，也会显示与当前连接关联的系统键盘。
    SystemChannels.textInput.invokeMethod('TextInput.show');
  }

  /// 切回虚拟键盘模式并弹出。
  void _switchToVirtualMode() {
    setState(() => _systemMode = false);
    _focusNode.unfocus();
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
        TextField(
          focusNode: _focusNode,
          controller: _controller,
          style: const TextStyle(color: kText, fontSize: 15),
          // 虚拟键盘模式：readOnly 阻止系统键盘弹出，避免双键盘叠加
          readOnly: !_systemMode,
          onTap: _systemMode ? null : _openKeyboard,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            errorText: error,
            suffixIcon: _systemMode
                ? IconButton(
                    tooltip: '公差键盘',
                    icon: const Text('±',
                        style: TextStyle(
                            color: kPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.bold)),
                    onPressed: _switchToVirtualMode,
                  )
                : null,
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
