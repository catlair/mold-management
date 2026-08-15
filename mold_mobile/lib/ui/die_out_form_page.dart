/// 牙板领用记录表单页：选择牙板 + 领用人 + 数量 + 领用时间 + 备注。
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/die_entry_service.dart';
import 'theme.dart';
import 'widgets/searchable_picker.dart';

class DieOutFormPage extends StatefulWidget {
  const DieOutFormPage({super.key});

  @override
  State<DieOutFormPage> createState() => _DieOutFormPageState();
}

class _DieOutFormPageState extends State<DieOutFormPage> {
  final _formKey = GlobalKey<FormState>();
  List<Map<String, Object?>> _dies = [];
  String? _dieId;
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
      appBar: AppBar(title: const Text('牙板领用')),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: kPrimary))
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  _fieldCard([
                    _dieSelector(),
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
                  FilledButton(
                    onPressed: _submitting ? null : _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: kPrimary,
                      minimumSize: const Size.fromHeight(48),
                    ),
                    child: _submitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : const Text('保存领用记录',
                            style: TextStyle(fontSize: 16)),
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
      controller: _useDate,
      style: const TextStyle(color: kText),
      readOnly: true,
      decoration: const InputDecoration(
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
    if (_dieId == null) {
      _toast('请选择牙板', error: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await DieEntryService.instance.addDieOut(
        dieId: _dieId!,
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
    return TextFormField(
      controller: c,
      style: const TextStyle(color: kText),
      keyboardType: number ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(labelText: label, hintText: hint),
      onChanged: (_) => setState(() {}),
      validator: validator,
    );
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? kDanger : kSurface,
      duration: const Duration(seconds: 2),
    ));
  }
}
