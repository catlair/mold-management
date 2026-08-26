/// 牙板入库记录表单页：选择牙板 + 数量 + 入库时间 + 状态 + 备注。
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/die_entry_service.dart';
import 'theme.dart';
import 'widgets/searchable_picker.dart';

class DieInFormPage extends StatefulWidget {
  const DieInFormPage({super.key});

  @override
  State<DieInFormPage> createState() => _DieInFormPageState();
}

class _DieInFormPageState extends State<DieInFormPage> {
  final _formKey = GlobalKey<FormState>();
  List<Map<String, Object?>> _dies = [];
  String? _dieId;
  final _quantity = TextEditingController();
  final _orderDate = TextEditingController();
  String _status = '已到货';
  final _remark = TextEditingController();
  bool _loading = true;
  bool _submitting = false;

  static const _statusOptions = ['已到货', '未到货', '已订购'];

  @override
  void initState() {
    super.initState();
    _orderDate.text = _now();
    _load();
  }

  String _now() => DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());

  @override
  void dispose() {
    _quantity.dispose();
    _orderDate.dispose();
    _remark.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await DbService.instance.rowsOf(Tables.dieInfo);
      if (!mounted) return;
      setState(() {
        _dies = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('加载牙板列表失败：$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: TDNavBar(
        title: '牙板入库',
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
                    _dieSelector(),
                    _textField(_quantity,
                        label: '入库数量 *', hint: '例如：10', number: true,
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? '请输入数量' : null),
                    _dateField(),
                    _statusSelector(),
                    _textField(_remark, label: '备注', hint: '选填'),
                  ]),
                  const SizedBox(height: 16),
                  TDButton(
                    text: '保存入库记录',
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

  /// 牙板显示文本（对齐 PC 端 `名称 (机型, 线径)`）。
  String _dieLabel(dynamic d) {
    final row = (d as Map?) ?? const {};
    final name = '${row['name'] ?? ''}'.trim();
    final machine = '${row['machineType'] ?? ''}'.trim();
    final wire = '${row['wireDiameter'] ?? ''}'.trim();
    final base = name.isEmpty ? '${row['id'] ?? ''}' : name;
    if (machine.isEmpty && wire.isEmpty) return base;
    return '$base ($machine, $wire)';
  }

  Widget _dieSelector() {
    final selected = _dies.where((d) => '${d['id'] ?? ''}' == _dieId).toList();
    final display = selected.isEmpty ? '' : _dieLabel(selected.first);
    return SearchablePickerField(
      displayText: display,
      items: _dies,
      labelOf: _dieLabel,
      searchTextOf: (d) {
        final row = (d as Map?) ?? const {};
        return '${row['name'] ?? ''} ${row['machineType'] ?? ''} '
            '${row['wireDiameter'] ?? ''} ${row['id'] ?? ''}';
      },
      valueOf: (d) => '${((d as Map?) ?? const {})['id'] ?? ''}',
      labelText: '选择牙板 *',
      hintText: '搜索牙板名称 / 机型 / 线径',
      requiredMessage: '请选择牙板',
      onSelected: (v) => setState(() => _dieId = v),
      validator: (v) => (_dieId == null) ? '请选择牙板' : null,
    );
  }

  Widget _dateField() {
    return TextFormField(
      controller: _orderDate,
      style: TextStyle(color: kText),
      readOnly: true,
      decoration: InputDecoration(
        labelText: '入库时间 *',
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
      initialDate: DateTime.tryParse(_orderDate.text) ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: '选择入库时间',
    );
    if (picked == null || !mounted) return;
    final time = DateTime.tryParse(_orderDate.text);
    final hours = time?.hour ?? now.hour;
    final minutes = time?.minute ?? now.minute;
    final combined = DateTime(
        picked.year, picked.month, picked.day, hours, minutes);
    setState(() => _orderDate.text = DateFormat('yyyy-MM-dd HH:mm:ss').format(combined));
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_dieId == null) {
      _toast('请选择牙板', error: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await DieEntryService.instance.addDieIn(
        dieId: _dieId!,
        quantity: _quantity.text.trim(),
        orderDate: _orderDate.text.trim(),
        status: _status,
        remark: _remark.text.trim(),
      );
      if (!mounted) return;
      _toast('入库记录添加成功');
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
