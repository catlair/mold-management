/// 冲头领用记录表单页：选择冲头 + 领用人 + 数量 + 领用时间 + 备注。
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/punch_entry_service.dart';
import 'theme.dart';
import 'widgets/searchable_picker.dart';

class PunchOutFormPage extends StatefulWidget {
  const PunchOutFormPage({super.key});

  @override
  State<PunchOutFormPage> createState() => _PunchOutFormPageState();
}

class _PunchOutFormPageState extends State<PunchOutFormPage> {
  final _formKey = GlobalKey<FormState>();
  List<Map<String, Object?>> _punches = [];
  String? _punchId;
  final _user = TextEditingController();
  final _quantity = TextEditingController();
  final _useDate = TextEditingController();
  final _remark = TextEditingController();
  bool _loading = true;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _useDate.text = _now();
    _load();
  }

  String _now() => DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());

  @override
  void dispose() {
    _user.dispose();
    _quantity.dispose();
    _useDate.dispose();
    _remark.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await DbService.instance.rowsOf(Tables.punchInfo);
      if (!mounted) return;
      setState(() {
        _punches = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('加载冲头列表失败：$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: TDNavBar(
        title: '冲头领用',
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
                    _punchSelector(),
                    _textField(_user, label: '领用人 *', hint: '例如：张三',
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? '请输入领用人' : null),
                    _textField(_quantity,
                        label: '领用数量 *', hint: '例如：5', number: true,
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? '请输入数量' : null),
                    _dateField(),
                    _textField(_remark, label: '备注', hint: '选填'),
                  ]),
                  const SizedBox(height: 16),
                  TDButton(
                    text: '保存领用记录',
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

  /// 冲头显示文本（对齐 PC 端 `名称 规格 材质`）。
  String _punchLabel(dynamic d) {
    final row = (d as Map?) ?? const {};
    final name = '${row['name'] ?? ''}'.trim();
    final spec = '${row['spec'] ?? ''}'.trim();
    final material = '${row['material'] ?? ''}'.trim();
    final base = name.isEmpty ? '${row['id'] ?? ''}' : name;
    final parts = [if (spec.isNotEmpty) spec, if (material.isNotEmpty) material];
    if (parts.isEmpty) return base;
    return '$base ${parts.join(' ')}';
  }

  Widget _punchSelector() {
    final selected =
        _punches.where((d) => '${d['id'] ?? ''}' == _punchId).toList();
    final display = selected.isEmpty ? '' : _punchLabel(selected.first);
    return SearchablePickerField(
      displayText: display,
      items: _punches,
      labelOf: _punchLabel,
      searchTextOf: (d) {
        final row = (d as Map?) ?? const {};
        return '${row['name'] ?? ''} ${row['spec'] ?? ''} '
            '${row['material'] ?? ''} ${row['id'] ?? ''}';
      },
      valueOf: (d) => '${((d as Map?) ?? const {})['id'] ?? ''}',
      labelText: '选择冲头 *',
      hintText: '搜索冲头名称 / 规格 / 材质',
      requiredMessage: '请选择冲头',
      onSelected: (v) => setState(() => _punchId = v),
      validator: (v) => (_punchId == null) ? '请选择冲头' : null,
    );
  }

  Widget _dateField() {
    return TextFormField(
      controller: _useDate,
      style: TextStyle(color: kText),
      readOnly: true,
      decoration: InputDecoration(
        labelText: '领用时间 *',
        suffixIcon: Icon(Icons.calendar_today, color: kTextDim, size: 18),
      ),
      onTap: () => _pickDate(),
    );
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_useDate.text) ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: '选择领用时间',
    );
    if (picked == null || !mounted) return;
    final time = DateTime.tryParse(_useDate.text);
    final hours = time?.hour ?? now.hour;
    final minutes = time?.minute ?? now.minute;
    final combined = DateTime(
        picked.year, picked.month, picked.day, hours, minutes);
    setState(() =>
        _useDate.text = DateFormat('yyyy-MM-dd HH:mm:ss').format(combined));
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_punchId == null) {
      _toast('请选择冲头', error: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await PunchEntryService.instance.addPunchOut(
        punchId: _punchId!,
        user: _user.text.trim(),
        quantity: _quantity.text.trim(),
        useDate: _useDate.text.trim(),
        remark: _remark.text.trim(),
      );
      if (!mounted) return;
      _toast('领用记录添加成功');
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
