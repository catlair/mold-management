/// 通用入库/使用记录表单页（配置驱动）：皮带/主模具/剪刀/上冲的
/// 入库记录与使用记录共用此页，[mode] 区分 in / out。
/// 选择主记录使用可搜索选择器（对齐牙板/冲头体验）。
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import '../core/business_entry_config.dart';
import '../data/db_service.dart';
import '../services/generic_entry_service.dart';
import 'theme.dart';
import 'widgets/searchable_picker.dart';

enum InOutMode { in_, out }

class GenericInOutPage extends StatefulWidget {
  final BusinessEntryConfig config;
  final InOutMode mode;
  const GenericInOutPage({super.key, required this.config, required this.mode});

  @override
  State<GenericInOutPage> createState() => _GenericInOutPageState();
}

class _GenericInOutPageState extends State<GenericInOutPage> {
  final _formKey = GlobalKey<FormState>();
  List<Map<String, Object?>> _items = [];
  String? _itemId;
  final _user = TextEditingController();
  final _quantity = TextEditingController();
  final _date = TextEditingController();
  String _status = '已到货';
  final _remark = TextEditingController();
  bool _loading = true;
  bool _submitting = false;

  static const _statusOptions = ['已到货', '未到货', '已订购'];

  bool get _isIn => widget.mode == InOutMode.in_;

  String get _title => _isIn ? widget.config.inLabel : widget.config.outLabel;

  @override
  void initState() {
    super.initState();
    _date.text = _now();
    _load();
  }

  String _now() => DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());

  @override
  void dispose() {
    _user.dispose();
    _quantity.dispose();
    _date.dispose();
    _remark.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows =
          await DbService.instance.rowsOf(widget.config.infoTable);
      if (!mounted) return;
      setState(() {
        _items = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('加载${widget.config.resourceName}列表失败：$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: TDNavBar(
        title: _title,
        backgroundColor: kSurface,
        titleColor: kText,
        backIconColor: kText,
        useDefaultBack: true,
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: kPrimary))
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  _fieldCard([
                    _itemSelector(),
                    if (!_isIn)
                      _textField(_user,
                          label: '使用人 *', hint: '例如：张三',
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? '请输入使用人'
                              : null),
                    _textField(_quantity,
                        label: '${_isIn ? '入库' : '使用'}数量 *',
                        hint: '例如：5',
                        number: true,
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? '请输入数量'
                            : null),
                    if (_isIn) _dateField('${widget.config.inLabel}时间 *'),
                    if (_isIn) _statusSelector(),
                    _textField(_remark, label: '备注', hint: '选填'),
                  ]),
                  const SizedBox(height: 16),
                  TDButton(
                    text: '保存$_title记录',
                    type: TDButtonType.fill,
                    theme: TDButtonTheme.primary,
                    size: TDButtonSize.large,
                    height: 48,
                    isBlock: true,
                    disabled: _submitting,
                    onTap: _submit,
                  ),
                ],
              ),
            ),
    );
  }

  /// 主记录显示文本（`名称 字段2 字段3` 拼接非空值）。
  String _itemLabel(dynamic d) {
    final row = (d as Map?) ?? const {};
    final name = '${row['name'] ?? ''}'.trim();
    final base = name.isEmpty ? '${row['id'] ?? ''}' : name;
    final parts = <String>[];
    for (final c in widget.config.infoTable.columns) {
      if (c.key == 'id' || c.key == 'name' || c.key == 'remark' ||
          c.key == 'safetyStock') {
        continue;
      }
      final v = '${row[c.key] ?? ''}'.trim();
      if (v.isNotEmpty) parts.add(v);
    }
    if (parts.isEmpty) return base;
    return '$base ${parts.join(' ')}';
  }

  Widget _itemSelector() {
    final selected =
        _items.where((d) => '${d['id'] ?? ''}' == _itemId).toList();
    final display = selected.isEmpty ? '' : _itemLabel(selected.first);
    return SearchablePickerField(
      displayText: display,
      items: _items,
      labelOf: _itemLabel,
      searchTextOf: (d) {
        final row = (d as Map?) ?? const {};
        final sb = StringBuffer('${row['name'] ?? ''} ${row['id'] ?? ''}');
        for (final c in widget.config.infoTable.columns) {
          if (c.key == 'id' || c.key == 'name' || c.key == 'remark') continue;
          sb.write(' ${row[c.key] ?? ''}');
        }
        return sb.toString();
      },
      valueOf: (d) => '${((d as Map?) ?? const {})['id'] ?? ''}',
      labelText: '选择${widget.config.resourceName} *',
      hintText: '搜索名称 / 规格 / 备注',
      requiredMessage: '请选择${widget.config.resourceName}',
      onSelected: (v) => setState(() => _itemId = v),
      validator: (v) => (_itemId == null) ? '请选择${widget.config.resourceName}' : null,
    );
  }

  Widget _dateField(String label) {
    return TextFormField(
      controller: _date,
      style: TextStyle(color: kText),
      readOnly: true,
      decoration: InputDecoration(
        labelText: label,
        suffixIcon: Icon(Icons.calendar_today, color: kTextDim, size: 18),
      ),
      onTap: () => _pickDate(),
    );
  }

  Widget _statusSelector() {
    return DropdownButtonFormField<String>(
      initialValue: _status,
      isExpanded: true,
      style: TextStyle(color: kText),
      dropdownColor: kSurface,
      decoration: const InputDecoration(labelText: '到货状态'),
      items: _statusOptions
          .map((s) => DropdownMenuItem(value: s, child: Text(s)))
          .toList(),
      onChanged: (v) => setState(() => _status = v ?? '已到货'),
    );
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_date.text) ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: _isIn ? '选择${widget.config.inLabel}时间' : '选择${widget.config.outLabel}时间',
    );
    if (picked == null || !mounted) return;
    final time = DateTime.tryParse(_date.text);
    final hours = time?.hour ?? now.hour;
    final minutes = time?.minute ?? now.minute;
    final combined =
        DateTime(picked.year, picked.month, picked.day, hours, minutes);
    setState(() => _date.text = DateFormat('yyyy-MM-dd HH:mm:ss').format(combined));
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_itemId == null) {
      _toast('请选择${widget.config.resourceName}', error: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      if (_isIn) {
        await GenericEntryService.instance.addIn(
          widget.config,
          itemId: _itemId!,
          quantity: _quantity.text.trim(),
          orderDate: _date.text.trim(),
          status: _status,
          remark: _remark.text.trim(),
        );
      } else {
        await GenericEntryService.instance.addOut(
          widget.config,
          itemId: _itemId!,
          user: _user.text.trim(),
          quantity: _quantity.text.trim(),
          useDate: _date.text.trim(),
          remark: _remark.text.trim(),
        );
      }
      if (!mounted) return;
      _toast('$_title记录添加成功');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      _toast('$e', error: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _fieldCard(List<Widget> fields) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            for (var i = 0; i < fields.length; i++) ...[
              if (i > 0) const SizedBox(height: 14),
              fields[i],
            ],
          ],
        ),
      ),
    );
  }

  Widget _textField(
    TextEditingController c, {
    required String label,
    String? hint,
    bool number = false,
    String? Function(String?)? validator,
  }) {
    if (validator == null) {
      // 无校验的普通字段 → TDInput（同一 controller / onChanged）。
      return TDInput(
        controller: c,
        leftLabel: label,
        hintText: hint,
        inputType: number ? TextInputType.number : TextInputType.text,
        backgroundColor: kCard,
        onChanged: (_) => setState(() {}),
      );
    }
    // 依赖 Form validator 的字段 → 保留 TextFormField 仅重绘边框配色。
    return TextFormField(
      controller: c,
      style: TextStyle(color: kText),
      keyboardType: number ? TextInputType.number : TextInputType.text,
      decoration: _deco(label: label, hint: hint),
      onChanged: (_) => setState(() {}),
      validator: validator,
    );
  }

  InputDecoration _deco({String? label, String? hint}) => InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: TextStyle(color: kTextDim),
        hintStyle: TextStyle(color: kTextDim),
        filled: true,
        fillColor: kCard,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        enabledBorder: _border(kBorder),
        focusedBorder: _border(kPrimary),
        errorBorder: _border(kDanger),
        focusedErrorBorder: _border(kDanger),
      );

  OutlineInputBorder _border(Color color) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: color),
      );

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? kDanger : kSurface,
      duration: const Duration(seconds: 2),
    ));
  }
}
