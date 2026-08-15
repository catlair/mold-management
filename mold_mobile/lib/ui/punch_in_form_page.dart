/// 冲头入库记录表单页：选择冲头 + 数量 + 入库时间 + 状态 + 备注。
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/punch_entry_service.dart';
import 'theme.dart';
import 'widgets/searchable_picker.dart';

class PunchInFormPage extends StatefulWidget {
  const PunchInFormPage({super.key});

  @override
  State<PunchInFormPage> createState() => _PunchInFormPageState();
}

class _PunchInFormPageState extends State<PunchInFormPage> {
  final _formKey = GlobalKey<FormState>();
  List<Map<String, Object?>> _punches = [];
  String? _punchId;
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
      appBar: AppBar(title: const Text('冲头入库')),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: kPrimary))
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  _fieldCard([
                    _punchSelector(),
                    _textField(_quantity,
                        label: '入库数量 *', hint: '例如：10', number: true,
                        validator: (v) =>
                            (v == null || v.trim().isEmpty) ? '请输入数量' : null),
                    _dateField(),
                    _statusSelector(),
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
                        : const Text('保存入库记录',
                            style: TextStyle(fontSize: 16)),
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
      controller: _orderDate,
      style: const TextStyle(color: kText),
      readOnly: true,
      decoration: const InputDecoration(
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
      style: const TextStyle(color: kText),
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
    if (_punchId == null) {
      _toast('请选择冲头', error: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await PunchEntryService.instance.addPunchIn(
        punchId: _punchId!,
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
