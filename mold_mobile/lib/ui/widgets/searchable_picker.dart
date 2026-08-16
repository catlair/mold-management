/// 通用可搜索选择器：点击输入框弹出搜索选择页，支持关键字过滤。
///
/// 使用场景：
///  - 预选项选择（机型/线径等）：[allowCreate] 为 true 时可直接输入新值。
///  - 数据选择（入库/领用选牙板等）：[items] 传入选项列表 + [labelOf] 自定义显示。
library;

import 'package:flutter/material.dart';

import '../../utils/die_normalize.dart';
import '../theme.dart';

/// 可搜索选择器表单字段（Form 内使用）。
class SearchablePickerField extends FormField<String> {
  SearchablePickerField({
    super.key,
    required this.displayText,
    required this.items,
    this.labelOf,
    this.searchTextOf,
    this.valueOf,
    this.allowCreate = false,
    required this.labelText,
    this.hintText = '',
    this.requiredMessage,
    this.onSelected,
    super.initialValue,
    super.validator,
  }) : super(
          builder: (state) => _SearchablePickerWidget(
            fieldState: state,
            displayText: displayText,
            items: items,
            labelOf: labelOf,
            searchTextOf: searchTextOf,
            valueOf: valueOf,
            allowCreate: allowCreate,
            labelText: labelText,
            hintText: hintText,
            requiredMessage: requiredMessage,
            onSelected: onSelected,
          ),
        );

  /// 输入框显示值（未选择时为空字符串）。
  final String displayText;
  /// 选项列表（[Map<String, Object?>] 行或字符串均可）。
  final List<dynamic> items;
  /// 取选项的显示文本。null 时按字符串直接显示。
  final String Function(dynamic item)? labelOf;
  /// 搜索时匹配的文本（默认用 labelOf 或字符串本身）。
  final String Function(dynamic item)? searchTextOf;
  /// 取选项的值。null 时按字符串本身。
  final String Function(dynamic item)? valueOf;
  /// 允许自由输入新值（对齐 PC 端 allow-create）。
  final bool allowCreate;
  /// 输入框标签。
  final String labelText;
  /// 输入框占位提示。
  final String hintText;
  /// 必填校验提示（null 表示不校验）。
  final String? requiredMessage;
  /// 选择变化回调。
  final ValueChanged<String>? onSelected;
}

class _SearchablePickerWidget extends StatelessWidget {
  final FormFieldState<String> fieldState;
  final String displayText;
  final List<dynamic> items;
  final String Function(dynamic item)? labelOf;
  final String Function(dynamic item)? searchTextOf;
  final String Function(dynamic item)? valueOf;
  final bool allowCreate;
  final String labelText;
  final String hintText;
  final String? requiredMessage;
  final ValueChanged<String>? onSelected;

  const _SearchablePickerWidget({
    required this.fieldState,
    required this.displayText,
    required this.items,
    required this.labelOf,
    required this.searchTextOf,
    required this.valueOf,
    required this.allowCreate,
    required this.labelText,
    required this.hintText,
    required this.requiredMessage,
    required this.onSelected,
  });

  String _labelOf(dynamic item) {
    if (labelOf != null) return labelOf!(item);
    return '$item';
  }

  @override
  Widget build(BuildContext context) {
    final error = fieldState.errorText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => _openPicker(context),
          borderRadius: BorderRadius.circular(10),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: labelText,
              hintText: hintText,
              errorText: error,
              suffixIcon: Icon(Icons.arrow_drop_down, color: kTextDim),
            ),
            child: Text(
              displayText.isEmpty ? hintText : displayText,
              style: TextStyle(
                color: displayText.isEmpty ? kTextDim : kText,
                fontSize: 15,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openPicker(BuildContext context) async {
    // 先释放当前输入框焦点/键盘：否则选择器关闭后焦点会回跳到原输入框，
    // 且 InkWell 不抢占焦点导致键盘常驻、失焦格式化不触发。
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _SearchPickerSheet(
        items: items,
        initialValue: fieldState.value ?? '',
        labelOf: _labelOf,
        searchTextOf: searchTextOf,
        valueOf: valueOf,
        allowCreate: allowCreate,
        labelText: labelText,
      ),
    );
    if (picked == null) return;
    // 自由输入模式：选中的文本即值
    fieldState.didChange(picked);
    onSelected?.call(picked);
  }
}

/// 底部搜索选择面板。
class _SearchPickerSheet extends StatefulWidget {
  final List<dynamic> items;
  final String initialValue;
  final String Function(dynamic item) labelOf;
  final String Function(dynamic item)? searchTextOf;
  final String Function(dynamic item)? valueOf;
  final bool allowCreate;
  final String labelText;
  const _SearchPickerSheet({
    required this.items,
    required this.initialValue,
    required this.labelOf,
    required this.searchTextOf,
    required this.valueOf,
    required this.allowCreate,
    required this.labelText,
  });

  @override
  State<_SearchPickerSheet> createState() => _SearchPickerSheetState();
}

class _SearchPickerSheetState extends State<_SearchPickerSheet> {
  final _search = TextEditingController();
  String _kw = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<dynamic> get _filtered {
    final items = widget.items;
    if (_kw.trim().isEmpty) return items;
    final k = normalizeSearch(_kw);
    return items.where((item) {
      final text = widget.searchTextOf != null
          ? widget.searchTextOf!(item)
          : widget.labelOf(item);
      return normalizeSearch(text).contains(k);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    final height = MediaQuery.of(context).size.height;
    return SafeArea(
      child: SizedBox(
        height: height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '选择${widget.labelText.replaceAll(' *', '')}',
                      style: TextStyle(
                          color: kText,
                          fontSize: 16,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: kTextDim),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                controller: _search,
                autofocus: true,
                style: TextStyle(color: kText),
                decoration: InputDecoration(
                  hintText: '搜索…',
                  prefixIcon: Icon(Icons.search, color: kTextDim),
                  suffixIcon: _kw.isEmpty
                      ? null
                      : IconButton(
                          icon: Icon(Icons.clear, color: kTextDim),
                          onPressed: () {
                            _search.clear();
                            setState(() => _kw = '');
                          },
                        ),
                ),
                onChanged: (v) => setState(() => _kw = v.trim()),
              ),
            ),
            Divider(color: kBorder, height: 1),
            Expanded(
              child: filtered.isEmpty
                  ? _emptyView()
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final item = filtered[i];
                        final value = widget.valueOf != null
                            ? widget.valueOf!(item)
                            : '$item';
                        final selected = value == widget.initialValue;
                        return ListTile(
                          title: Text(
                            widget.labelOf(item),
                            style: TextStyle(color: kText),
                          ),
                          trailing: selected
                              ? Icon(Icons.check,
                                  color: kPrimary, size: 20)
                              : null,
                          onTap: () => Navigator.of(context).pop(value),
                        );
                      },
                    ),
            ),
            // 自由输入模式：底部提供「使用输入的新值」
            if (widget.allowCreate && _kw.trim().isNotEmpty) ...[
              Divider(color: kBorder, height: 1),
              ListTile(
                leading: Icon(Icons.add_circle_outline,
                    color: kPrimary, size: 20),
                title: Text(
                  '使用「${_kw.trim()}」',
                  style: TextStyle(color: kPrimary),
                ),
                onTap: () => Navigator.of(context).pop(_kw.trim()),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _emptyView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.search_off, color: kTextDim, size: 40),
          const SizedBox(height: 8),
          Text('无匹配项', style: TextStyle(color: kTextDim)),
          if (widget.allowCreate && _kw.trim().isNotEmpty)
            TextButton(
              onPressed: () => Navigator.of(context).pop(_kw.trim()),
              child: Text('使用「${_kw.trim()}」',
                  style: TextStyle(color: kPrimary)),
            ),
        ],
      ),
    );
  }
}
