/// 通用主记录表单页（配置驱动）：为皮带/主模具/剪刀/上冲等业务提供
/// 新增/编辑主记录能力，字段由 TableDef 动态生成（对齐 PC 端自由文本录入）。
library;

import 'package:flutter/material.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import '../core/business_entry_config.dart';
import '../core/constants.dart';
import '../services/generic_entry_service.dart';
import 'theme.dart';

class GenericFormPage extends StatefulWidget {
  final BusinessEntryConfig config;
  /// 编辑时传入待编辑记录（含 id）；新增为 null。
  final Map<String, Object?>? existing;
  const GenericFormPage({super.key, required this.config, this.existing});

  @override
  State<GenericFormPage> createState() => _GenericFormPageState();
}

class _GenericFormPageState extends State<GenericFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _controllers = {};
  bool get _isEdit => widget.existing != null;
  bool _submitting = false;

  /// 表单字段定义（排除 id）：name 必填，safetyStock 数字，remark 多行，其余文本。
  List<ColumnDef> get _fields =>
      widget.config.infoTable.columns.where((c) => c.key != 'id').toList();

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    for (final c in _fields) {
      _controllers[c.key] =
          TextEditingController(text: '${e?[c.key] ?? ''}'.trim());
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, String> _collect() {
    return {
      for (final c in _fields) c.key: _controllers[c.key]!.text.trim(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final title =
        '${_isEdit ? '编辑' : '新增'}${widget.config.resourceName}';
    return Scaffold(
      backgroundColor: kBg,
      appBar: TDNavBar(
        title: title,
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
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    for (var i = 0; i < _fields.length; i++) ...[
                      if (i > 0) const SizedBox(height: 14),
                      _fieldOf(_fields[i]),
                    ],
                  ],
                ),
              ),
            ),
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

  Widget _fieldOf(ColumnDef c) {
    final controller = _controllers[c.key]!;
    final isName = c.key == 'name';
    final isSafety = c.key == 'safetyStock';
    final isRemark = c.key == 'remark';
    if (!isName) {
      // 无校验的普通字段 → TDInput（同一 controller / onChanged）。
      return TDInput(
        controller: controller,
        leftLabel: c.header,
        hintText: isRemark ? '选填' : null,
        inputType: isSafety ? TextInputType.number : TextInputType.text,
        maxLines: isRemark ? 3 : 1,
        backgroundColor: kCard,
        onChanged: (_) => setState(() {}),
      );
    }
    // name 必填依赖 Form validator → 保留 TextFormField 仅重绘边框配色。
    return TextFormField(
      controller: controller,
      style: TextStyle(color: kText),
      keyboardType: TextInputType.text,
      decoration: _deco(label: '${c.header} *'),
      onChanged: (_) => setState(() {}),
      validator: (v) => (v == null || v.trim().isEmpty)
          ? '请输入${c.header}'
          : null,
    );
  }

  InputDecoration _deco({String? label}) => InputDecoration(
        labelText: label,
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

  Future<void> _submit() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _submitting = true);
    try {
      await GenericEntryService.instance.saveInfo(
        widget.config,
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

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? kDanger : kSurface,
      duration: const Duration(seconds: 2),
    ));
  }
}
