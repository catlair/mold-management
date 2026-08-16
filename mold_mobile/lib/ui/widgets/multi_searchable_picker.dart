/// 多选可搜索选择器：点击输入框弹出搜索选择页，支持关键字过滤与多选。
///
/// 对齐 PC 端 `el-select multiple filterable`：显示已选项，点击弹出面板勾选，
/// 支持直接输入新值（allowCreate）。提供「无」选项时启用互斥逻辑
/// （选中「无」则清空其它项，选择具体项则移除「无」）。
library;

import 'package:flutter/material.dart';

import '../../utils/die_normalize.dart';
import '../theme.dart';

class MultiSearchablePickerField extends FormField<List<String>> {
  MultiSearchablePickerField({
    super.key,
    required this.displayText,
    required this.items,
    this.labelOf,
    this.searchTextOf,
    this.valueOf,
    this.allowCreate = false,
    this.noneOption,
    required this.labelText,
    this.hintText = '',
    this.requiredMessage,
    this.onChanged,
    this.matchFilter,
    super.initialValue,
    super.validator,
  }) : super(
          builder: (state) => _MultiSearchablePickerWidget(
            fieldState: state,
            displayText: displayText,
            items: items,
            labelOf: labelOf,
            searchTextOf: searchTextOf,
            valueOf: valueOf,
            allowCreate: allowCreate,
            noneOption: noneOption,
            labelText: labelText,
            hintText: hintText,
            requiredMessage: requiredMessage,
            onChanged: onChanged,
            matchFilter: matchFilter,
          ),
        );

  /// 输入框显示值（已选项的拼接文本）。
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
  /// 「无」选项的值（如 '无'）；提供时启用互斥逻辑。
  final String? noneOption;
  /// 输入框标签。
  final String labelText;
  /// 输入框占位提示。
  final String hintText;
  /// 必填校验提示（null 表示不校验）。
  final String? requiredMessage;
  /// 选择变化回调。
  final ValueChanged<List<String>>? onChanged;
  /// 语义匹配器（如冲头简写↔全写 matchPunchNames），搜索时优先用于命中判断。
  /// 接收选项对象本身（[items] 的元素）与关键字，由调用方决定如何判断。
  final bool Function(dynamic item, String keyword)? matchFilter;
}

class _MultiSearchablePickerWidget extends StatelessWidget {
  final FormFieldState<List<String>> fieldState;
  final String displayText;
  final List<dynamic> items;
  final String Function(dynamic item)? labelOf;
  final String Function(dynamic item)? searchTextOf;
  final String Function(dynamic item)? valueOf;
  final bool allowCreate;
  final String? noneOption;
  final String labelText;
  final String hintText;
  final String? requiredMessage;
  final ValueChanged<List<String>>? onChanged;
  final bool Function(dynamic item, String keyword)? matchFilter;

  const _MultiSearchablePickerWidget({
    required this.fieldState,
    required this.displayText,
    required this.items,
    required this.labelOf,
    required this.searchTextOf,
    required this.valueOf,
    required this.allowCreate,
    required this.noneOption,
    required this.labelText,
    required this.hintText,
    required this.requiredMessage,
    required this.onChanged,
    required this.matchFilter,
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
    final picked = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _MultiSearchPickerSheet(
        items: items,
        selected: [...(fieldState.value ?? [])],
        labelOf: _labelOf,
        searchTextOf: searchTextOf,
        valueOf: valueOf,
        allowCreate: allowCreate,
        noneOption: noneOption,
        labelText: labelText,
        matchFilter: matchFilter,
      ),
    );
    if (picked == null) return;
    fieldState.didChange(picked);
    onChanged?.call(picked);
  }
}

class _MultiSearchPickerSheet extends StatefulWidget {
  final List<dynamic> items;
  final List<String> selected;
  final String Function(dynamic item) labelOf;
  final String Function(dynamic item)? searchTextOf;
  final String Function(dynamic item)? valueOf;
  final bool allowCreate;
  final String? noneOption;
  final String labelText;
  final bool Function(dynamic item, String keyword)? matchFilter;
  const _MultiSearchPickerSheet({
    required this.items,
    required this.selected,
    required this.labelOf,
    required this.searchTextOf,
    required this.valueOf,
    required this.allowCreate,
    required this.noneOption,
    required this.labelText,
    required this.matchFilter,
  });

  @override
  State<_MultiSearchPickerSheet> createState() => _MultiSearchPickerSheetState();
}

class _MultiSearchPickerSheetState extends State<_MultiSearchPickerSheet> {
  final _search = TextEditingController();
  String _kw = '';
  late final Set<String> _sel = widget.selected.toSet();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<dynamic> get _filtered {
    final items = widget.items;
    if (_kw.trim().isEmpty) return items;
    final k = normalizeSearch(_kw);
    // 调用方提供语义匹配器（如冲头简写↔全写）时，完全由它决定命中
    // （调用方自行控制匹配范围，如只匹配名称）；否则退回文本包含匹配。
    if (widget.matchFilter != null) {
      return items.where((item) => widget.matchFilter!(item, _kw)).toList();
    }
    return items.where((item) {
      final text = widget.searchTextOf != null
          ? widget.searchTextOf!(item)
          : widget.labelOf(item);
      return normalizeSearch(text).contains(k);
    }).toList();
  }

  void _toggle(String value) {
    setState(() {
      final hasNone = widget.noneOption != null && value == widget.noneOption;
      if (hasNone) {
        // 选中「无」：清空其它项
        _sel
          ..clear()
          ..add(value);
      } else {
        // 选择具体项：移除「无」
        if (widget.noneOption != null) _sel.remove(widget.noneOption);
        if (!_sel.remove(value)) _sel.add(value);
      }
    });
  }

  void _confirm() {
    Navigator.of(context).pop(_sel.toList());
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    final media = MediaQuery.of(context);
    final height = media.size.height;
    final searchActive = _kw.trim().isNotEmpty;
    return SafeArea(
      // 键盘弹出时整体上移，避免覆盖底部按钮与列表。
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: SizedBox(
          height: height * 0.78,
          child: Column(
            children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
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
                  TextButton(
                    onPressed: () => setState(() => _sel.clear()),
                    child: Text('清空',
                        style: TextStyle(color: kTextDim)),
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
                      // 「无」选项仅在未搜索时固定在列表顶部（选中即互斥清空其它项）；
                      // 一旦输入关键字，隐藏「无」，只展示搜索命中的项。
                      itemCount:
                          filtered.length + (!searchActive && widget.noneOption != null ? 1 : 0),
                      itemBuilder: (_, i) {
                        final noneAtTop = !searchActive && widget.noneOption != null;
                        if (noneAtTop && i == 0) {
                          final noneVal = widget.noneOption!;
                          final checked = _sel.contains(noneVal);
                          return ListTile(
                            title: Text(noneVal,
                                style: TextStyle(color: kText)),
                            trailing: checked
                                ? Icon(Icons.check_circle,
                                    color: kPrimary, size: 20)
                                : Icon(Icons.circle_outlined,
                                    color: kTextDim, size: 20),
                            onTap: () => _toggle(noneVal),
                          );
                        }
                        final item = filtered[i - (noneAtTop ? 1 : 0)];
                        final value = widget.valueOf != null
                            ? widget.valueOf!(item)
                            : '$item';
                        final checked = _sel.contains(value);
                        return ListTile(
                          title: Text(
                            widget.labelOf(item),
                            style: TextStyle(color: kText),
                          ),
                          trailing: checked
                              ? Icon(Icons.check_circle,
                                  color: kPrimary, size: 20)
                              : Icon(Icons.circle_outlined,
                                  color: kTextDim, size: 20),
                          onTap: () => _toggle(value),
                        );
                      },
                    ),
            ),
            Divider(color: kBorder, height: 1),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _confirm,
                    style: FilledButton.styleFrom(
                      backgroundColor: kPrimary,
                      minimumSize: const Size.fromHeight(44),
                    ),
                    child: Text('确定（已选 ${_sel.length} 项）'),
                  ),
                ),
              ),
            ),
            ],
          ),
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
              onPressed: () => _toggle(_kw.trim()),
              child: Text('新增「${_kw.trim()}」',
                  style: TextStyle(color: kPrimary)),
            ),
        ],
      ),
    );
  }
}
