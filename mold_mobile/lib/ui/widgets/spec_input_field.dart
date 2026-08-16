/// 规格输入字段：对齐 PC 端 SpecInput.vue。
///
/// 稳定方案：系统键盘 + 内联公差快捷栏。
///  - 输入框为普通可编辑 TextField（系统键盘原生可靠弹出，可输入任意内容）。
///  - 输入框下方显示公差符号快捷栏（+ - ± / ~ × = W Φ 介 介厚 垫 束 割尾），
///    点击将符号插入到光标位置。
///  - 输入即归一：实时预览「将保存为」规范值 + 解析警告。
library;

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
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    final init = widget.fieldState.value ?? widget.placeholder ?? '';
    _controller = TextEditingController(text: init);
    _controller.addListener(_onControllerChanged);
    // 对齐 PC 端 SpecInput.vue 的 handleBlur → normalizeValue：
    // 失焦时把输入框内容统一为规范显示值（如 2*6 → 2 × 6）。
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus) _normalizeValue();
  }

  /// 输入即归一：失焦时把内容替换为规范显示值（若可解析且不同）。
  void _normalizeValue() {
    final raw = _controller.text.trim();
    if (raw.isEmpty) return;
    final parsed = parseSpecText(raw);
    final normalized = parsed.display;
    if (normalized.isNotEmpty && normalized != _controller.text) {
      _controller.value = TextEditingValue(
        text: normalized,
        selection: TextSelection.collapsed(offset: normalized.length),
      );
    }
  }

  void _onControllerChanged() {
    widget.fieldState.didChange(_controller.text);
    widget.onChanged?.call(_controller.text);
  }

  ParsedSpec get _parsed => parseSpecText(_controller.text);

  /// 在光标处插入公差符号（含选区替换），随后光标移到插入内容之后。
  void _insertSymbol(String text) {
    final sel = _controller.selection;
    final value = _controller.text;
    final start = sel.isValid ? sel.start : value.length;
    final end = sel.isValid ? sel.end : value.length;
    _controller.value = TextEditingValue(
      text: '${value.substring(0, start)}$text${value.substring(end)}',
      selection: TextSelection.collapsed(offset: start + text.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.fieldState.errorText;
    final parsed = _parsed;
    // 整个字段（输入框+快捷栏+信息区）作为同一 TapRegion：
    // 点击组件内（如快捷栏插入符号）不触发失焦；
    // 点击组件外部（选择器/空白处）释放焦点，触发失焦格式化 _normalizeValue，
    // 否则焦点常驻导致格式化永不执行、键盘无法收起。
    return TapRegion(
      groupId: _focusNode,
      onTapOutside: (_) => _focusNode.unfocus(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            focusNode: _focusNode,
            style: TextStyle(color: kText, fontSize: 15),
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: widget.label,
              hintText: widget.hint,
              errorText: error,
            ),
          ),
          // 公差符号快捷栏
          _quickBar(),
          // 信息区：解析预览 / 警告 / 文本提示
          SizedBox(
            height: 24,
            child: _infoLine(parsed),
          ),
        ],
      ),
    );
  }

  /// 公差符号快捷栏：点击插入到光标位置。
  Widget _quickBar() {
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(top: 6),
        itemCount: widget.quickKeys.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, i) {
          final key = widget.quickKeys[i];
          return InkWell(
            onTap: () => _insertSymbol(key),
            borderRadius: BorderRadius.circular(6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: kPrimary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: kPrimary.withValues(alpha: 0.35)),
              ),
              alignment: Alignment.center,
              child: Text(key,
                  style: TextStyle(
                      color: kPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600)),
            ),
          );
        },
      ),
    );
  }

  Widget _infoLine(ParsedSpec parsed) {
    final raw = _controller.text;
    if (parsed.warning != null) {
      return Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: kWarn, size: 14),
          const SizedBox(width: 4),
          Expanded(
            child: Text(parsed.warning!,
                style: TextStyle(color: kWarn, fontSize: 12),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      );
    }
    if (parsed.kind == SpecKind.text && raw.trim().isNotEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text('将以原文保存（未识别为尺寸/公差格式）',
            style: TextStyle(color: kTextDim, fontSize: 12)),
      );
    }
    if (parsed.display.isNotEmpty && raw.trim() != parsed.display) {
      return Row(
        children: [
          Text('将保存为',
              style: TextStyle(color: kTextDim, fontSize: 12)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(parsed.display,
                style: TextStyle(
                    color: kPrimary, fontSize: 12, fontWeight: FontWeight.w600),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      );
    }
    return const SizedBox.shrink();
  }
}
