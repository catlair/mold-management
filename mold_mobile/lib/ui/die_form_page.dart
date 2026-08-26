/// 牙板主记录表单页：新增 / 编辑 / 删除牙板。
/// 字段：名称/机型/线径（必填）、安全库存、备注。
/// 机型/线径为可搜索预选项下拉（对齐 PC 端 el-select filterable allow-create）。
/// 带实时重复检测（对齐桌面端）。
library;

import 'package:flutter/material.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/die_entry_service.dart';
import '../utils/die_normalize.dart';
import '../utils/picker_options.dart';
import 'theme.dart';
import 'widgets/searchable_picker.dart';

/// 牙板机型默认预选项（对齐 PC 端 dieMachineTypeApi 默认值）。
const List<String> kDieMachineTypeDefaults = ['003', '3/16', '1/4', '6R'];

class DieFormPage extends StatefulWidget {
  /// 编辑时传入待编辑记录（含 id）；新增为 null。
  final Map<String, Object?>? existing;
  const DieFormPage({super.key, this.existing});

  @override
  State<DieFormPage> createState() => _DieFormPageState();
}

class _DieFormPageState extends State<DieFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _safety;
  late final TextEditingController _remark;

  String _machine = '';
  String _wire = '';

  bool get _isEdit => widget.existing != null;

  bool _submitting = false;
  List<String> _machineOptions = [];
  List<String> _wireOptions = [];

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    String f(String k) => '${e?[k] ?? ''}'.trim();
    _name = TextEditingController(text: f('name'));
    _machine = f('machineType');
    _wire = f('wireDiameter');
    _safety = TextEditingController(text: f('safetyStock'));
    _remark = TextEditingController(text: f('remark'));
    _loadOptions();
  }

  Future<void> _loadOptions() async {
    try {
      final results = await Future.wait([
        collectFieldOptions(Tables.dieInfo, 'machineType',
            defaults: kDieMachineTypeDefaults),
        collectFieldOptions(Tables.dieInfo, 'wireDiameter'),
      ]);
      if (!mounted) return;
      setState(() {
        _machineOptions = results[0];
        _wireOptions = results[1];
      });
    } catch (_) {
      // 预选项加载失败不影响录入，保留默认
      setState(() {
        _machineOptions = [...kDieMachineTypeDefaults];
        _wireOptions = [];
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _safety.dispose();
    _remark.dispose();
    super.dispose();
  }

  Map<String, String> _collect() => {
        'name': _name.text.trim(),
        'machineType': _machine.trim(),
        'wireDiameter': _wire.trim(),
        'safetyStock': _safety.text.trim(),
        'remark': _remark.text.trim(),
      };

  /// 当前表单与编辑前是否一致（一致则跳过重复检测）。
  bool get _unchangedFromExisting {
    if (!_isEdit) return false;
    final e = widget.existing;
    return dieUniqueKey(
          _name.text.trim(),
          _machine.trim(),
          _wire.trim(),
        ) ==
        dieUniqueKey(
          '${e?['name'] ?? ''}',
          '${e?['machineType'] ?? ''}',
          '${e?['wireDiameter'] ?? ''}',
        );
  }

  /// 实时重复检测：完全重复（阻止）/ 近似重复（提示，可继续）。
  Future<DieDuplicateMatch?> _detectDuplicate() async {
    if (_name.text.trim().isEmpty ||
        _machine.trim().isEmpty ||
        _wire.trim().isEmpty ||
        _unchangedFromExisting) {
      return null;
    }
    final rows = await DbService.instance.rowsOf(Tables.dieInfo);
    return findDieDuplicate(
      _collect(),
      rows,
      excludeId: _isEdit ? '${widget.existing?['id'] ?? ''}' : '',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: TDNavBar(
        title: _isEdit ? '编辑牙板' : '新增牙板',
        backgroundColor: kSurface,
        titleColor: kText,
        backIconColor: kText,
        useDefaultBack: true,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          children: [
            _fieldCard([
              _textField(_name, label: '名称 *', hint: '例如：M3 牙板',
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? '请输入名称' : null),
              _machinePicker(),
              _wirePicker(),
              _textField(_safety, label: '安全库存', hint: '例如：10'),
              _textField(_remark, label: '备注', hint: '选填'),
            ]),
            const SizedBox(height: 12),
            _DuplicateBanner(detect: _detectDuplicate),
            const SizedBox(height: 16),
            TDButton(
              text: _isEdit ? '保存修改' : '保存',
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

  Widget _machinePicker() {
    return SearchablePickerField(
      displayText: _machine,
      items: _machineOptions,
      allowCreate: true,
      labelText: '机型 *',
      hintText: '请选择或输入机型',
      requiredMessage: '请输入机型',
      onSelected: (v) => setState(() => _machine = v),
      validator: (v) => (_machine.trim().isEmpty) ? '请输入机型' : null,
    );
  }

  Widget _wirePicker() {
    return SearchablePickerField(
      displayText: _wire,
      items: _wireOptions,
      allowCreate: true,
      labelText: '线径 *',
      hintText: '请选择或输入线径',
      requiredMessage: '请输入线径',
      onSelected: (v) => setState(() => _wire = v),
      validator: (v) => (_wire.trim().isEmpty) ? '请输入线径' : null,
    );
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    // 重复检测
    try {
      final dup = await _detectDuplicate();
      if (dup != null && dup.kind == 'exact') {
        _toast('已存在完全相同的牙板，请勿重复保存', error: true);
        return;
      }
      if (dup != null && dup.kind == 'similar') {
        final differs = dup.differingFields.isEmpty
            ? '已有近似牙板'
            : '已有近似牙板（不同字段：${dup.differingFields.join('、')}）';
        final confirmed =
            await _confirmNearDuplicate(differs, '${dup.record['name'] ?? ''}');
        if (!confirmed) return;
      }
    } catch (e) {
      _toast('重复检测失败：$e', error: true);
      return;
    }

    setState(() => _submitting = true);
    try {
      await DieEntryService.instance.saveDie(
        _collect(),
        existingId: _isEdit ? '${widget.existing?['id'] ?? ''}' : null,
      );
      if (!mounted) return;
      _toast(_isEdit ? '保存成功' : '添加成功');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      _toast('$e', error: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<bool> _confirmNearDuplicate(String message, String existingName) async {
    var confirmed = false;
    await showDialog(
      context: context,
      builder: (ctx) => TDConfirmDialog(
        title: '存在近似牙板',
        content: '$message\n（已有：$existingName）\n是否仍要保存？',
        buttonText: '仍要保存',
        showCloseButton: true,
        action: () {
          confirmed = true;
          Navigator.pop(ctx);
        },
      ),
    );
    return confirmed;
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? kDanger : kSurface,
      duration: const Duration(seconds: 2),
    ));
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
    String? Function(String?)? validator,
  }) {
    if (validator == null) {
      // 无校验的普通字段 → TDInput（同一 controller / onChanged）。
      return TDInput(
        controller: c,
        leftLabel: label,
        hintText: hint,
        backgroundColor: kCard,
        onChanged: (_) => setState(() {}),
      );
    }
    // 依赖 Form validator 的字段 → 保留 TextFormField 仅重绘边框配色。
    return TextFormField(
      controller: c,
      style: TextStyle(color: kText),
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
}

/// 重复检测横幅：表单必填项变化时实时展示完全/近似重复提示。
class _DuplicateBanner extends StatelessWidget {
  final Future<DieDuplicateMatch?> Function() detect;
  const _DuplicateBanner({required this.detect});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<DieDuplicateMatch?>(
      future: detect(),
      builder: (context, snap) {
        final dup = snap.data;
        if (dup == null) return const SizedBox.shrink();
        final isExact = dup.kind == 'exact';
        final differs = dup.differingFields.isEmpty
            ? ''
            : '（不同字段：${dup.differingFields.join('、')}）';
        final text = isExact
            ? '已存在完全相同的牙板，无法保存'
            : '存在近似牙板$differs，保存前请确认';
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: (isExact ? kDanger : kWarn).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: (isExact ? kDanger : kWarn).withValues(alpha: 0.4)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(isExact ? Icons.block : Icons.warning_amber_rounded,
                  color: isExact ? kDanger : kWarn, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                      color: isExact ? kDanger : kWarn, fontSize: 13),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
