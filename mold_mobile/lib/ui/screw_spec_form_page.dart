/// 螺丝规格表单页：新增 / 编辑螺丝规格。
/// 对齐 PC 端 ScrewSpec.vue：
///  - 头型/牙型/线材/电镀/客户 为可搜索预选项（历史数据收集 + 常用电镀预置）
///  - 冲头/牙板 为多选可搜索选择器（含「无」互斥）
///  - 名称必填；重复检测仅提示不阻止（用户可强制保存）
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/screw_spec_entry_service.dart';
import '../utils/die_normalize.dart';
import '../utils/picker_options.dart';
import '../utils/spec_normalize.dart';
import 'theme.dart';
import 'widgets/multi_searchable_picker.dart';
import 'widgets/searchable_picker.dart';
import 'widgets/spec_input_field.dart';

/// 常用电镀预置（对齐 PC 端 COMMON_PLATING_OPTIONS）。
const List<String> kCommonPlatingOptions = [
  '无', '白锌', '彩锌', '蓝白锌', '黑锌', '镀镍', '镀铜', '发黑', '达克罗',
];

class ScrewSpecFormPage extends StatefulWidget {
  /// 编辑时传入待编辑记录（含 id）；新增为 null。
  final Map<String, Object?>? existing;
  const ScrewSpecFormPage({super.key, this.existing});

  @override
  State<ScrewSpecFormPage> createState() => _ScrewSpecFormPageState();
}

class _ScrewSpecFormPageState extends State<ScrewSpecFormPage> {
  final _formKey = GlobalKey<FormState>();

  late final Map<String, TextEditingController> _texts = {};

  String _headType = '';
  String _threadType = '';
  String _wireMaterial = '';
  String _plating = '';
  String _customer = '';
  /// 螺丝名称（规格）：用 SpecInputField，失焦/保存时归一化（如 2*6 → 2 × 6）。
  String _nameValue = '';
  List<String> _punchNames = [];
  List<String> _dieNames = [];

  bool get _isEdit => widget.existing != null;
  bool _submitting = false;

  List<String> _headTypeOptions = [];
  List<String> _threadTypeOptions = [];
  List<String> _wireMaterialOptions = [];
  List<String> _platingOptions = [];
  List<String> _customerOptions = [];
  List<Map<String, Object?>> _punches = [];
  List<Map<String, Object?>> _dies = [];

  /// 编辑初始冲头/牙板名称（本地关联表解析或主表字段）。
  late List<String> _initPunchNames;
  late List<String> _initDieNames;

  /// 普通文本输入（键盘直接输入）。
  static const List<String> _plainTextKeys = [
    'externalId', 'customerInventoryCode', 'remark',
  ];

  /// 公差尺寸字段：使用公差虚拟键盘（SpecInputField）。
  static const List<String> _toleranceKeys = [
    'headSize', 'headHeight', 'length', 'threadDiameter', 'shankLength',
  ];

  /// 公差尺寸字段当前值。
  final Map<String, String> _toleranceValues = {};

  /// 公差字段 label 提示。
  static const Map<String, String> _toleranceHints = {
    'headSize': '如 9.1~9.3、5.3±0.1',
    'headHeight': '如 2.3~2.4、2.3±0.1',
    'length': '如 8±0.5、8-0.5、7.7~8.1',
    'threadDiameter': '如 2.5~2.6、4.22-0.18',
    'shankLength': '如 11、11±0.1',
  };

  /// 公差字段显示 label。
  static const Map<String, String> _toleranceLabels = {
    'headSize': '头/垫片大小',
    'headHeight': '头高',
    'length': '长度',
    'threadDiameter': '牙径',
    'shankLength': '光钉长度',
  };

  /// 拆分主表冲头/牙板字段的多个名称（支持逗号、中文逗号、顿号分隔）。
  static List<String> _splitNames(String raw) {
    return raw
        .split(RegExp(r'[,，、;；]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    String f(String k) => '${e?[k] ?? ''}'.trim();
    for (final k in _plainTextKeys) {
      _texts[k] = TextEditingController(text: f(k));
    }
    for (final k in _toleranceKeys) {
      _toleranceValues[k] = f(k);
    }
    _nameValue = f('name');
    _headType = f('headType');
    _threadType = f('threadType');
    _wireMaterial = f('wireMaterial');
    _plating = f('plating');
    _customer = f('customer');
    final punchRaw = f('punch');
    final dieRaw = f('die');
    // 主表字段可能是「名称 机型 线径」或多个逗号/顿号分隔的完整显示值，
    // 按分隔符拆成多个名称（历史数据格式兼容）。
    // 主表为「无」时保留为 ['无']（业务上「无」≠未关联：未关联存空串）。
    _initPunchNames = (punchRaw.isEmpty)
        ? []
        : (punchRaw == '无' ? ['无'] : _splitNames(punchRaw));
    _initDieNames = (dieRaw.isEmpty)
        ? []
        : (dieRaw == '无' ? ['无'] : _splitNames(dieRaw));
    _punchNames = [..._initPunchNames];
    _dieNames = [..._initDieNames];
    _loadOptions();
  }

  Future<void> _loadOptions() async {
    try {
      final punches = await DbService.instance.rowsOf(Tables.punchInfo);
      final dies = await DbService.instance.rowsOf(Tables.dieInfo);
      final results = await Future.wait([
        collectFieldOptions(Tables.screwSpec, 'headType'),
        collectFieldOptions(Tables.screwSpec, 'threadType'),
        collectFieldOptions(Tables.screwSpec, 'wireMaterial'),
        collectFieldOptions(Tables.screwSpec, 'plating',
            defaults: kCommonPlatingOptions),
        collectFieldOptions(Tables.screwSpec, 'customer'),
      ]);
      if (!mounted) return;
      setState(() {
        _headTypeOptions = results[0];
        _threadTypeOptions = results[1];
        _wireMaterialOptions = results[2];
        _platingOptions = results[3];
        _customerOptions = results[4];
        _punches = punches;
        _dies = dies;
      });
      // 编辑模式：从关联表加载已选冲头/牙板（真源，对齐 PC 端 _punchNames/_dieNames），
      // 避免只依赖主表字段（主表仅存第一个/历史拼接格式，会丢关联或整体当一条）。
      if (_isEdit) {
        _punchNames = await _loadLinkedNames(
          Tables.punchRel, 'punchId', punches,
          fallback: _initPunchNames,
          displayOf: (info) => _punchKey(info),
        );
        _dieNames = await _loadLinkedNames(
          Tables.dieRel, 'dieId', dies,
          fallback: _initDieNames,
          displayOf: (info) => ScrewSpecEntryService.instance
              .dieDisplayValue(info),
        );
      }
    } catch (_) {
      setState(() {
        _platingOptions = [...kCommonPlatingOptions];
      });
    }
  }

  /// 从关联表加载该螺丝已关联的冲头/牙板显示名称（对齐 PC 端 syncLinks 语义）。
  /// [relTable] 关联表；[itemIdKey] 关联表中的冲头/牙板 id 列；
  /// [infos] 本地信息表全部行（punchInfo 或 dieInfo）；
  /// [displayOf] 把一条信息记录转为显示名称（冲头取 name，牙板用 dieDisplayValue）；
  /// [fallback] 关联表为空时回退主表字段解析结果。
  Future<List<String>> _loadLinkedNames(
    TableDef relTable,
    String itemIdKey,
    List<Map<String, Object?>> infos,
    {required List<String> fallback,
    required String Function(Map<String, Object?>) displayOf,
  }) async {
    try {
      final relRows = await DbService.instance.queryWhere(
        relTable,
        where: 'screwSpecId = ?',
        whereArgs: ['${widget.existing?['id'] ?? ''}'],
      );
      if (relRows.isEmpty) return fallback;
      final byId = {for (final i in infos) '${i['id'] ?? ''}': i};
      final names = <String>[];
      final seen = <String>{};
      for (final r in relRows) {
        final itemId = '${r[itemIdKey] ?? ''}';
        final info = byId[itemId];
        if (info == null) continue;
        final name = displayOf(info);
        if (name.isNotEmpty && seen.add(name)) names.add(name);
      }
      // 关联表有数据则优先用关联表（真源），否则回退主表字段解析。
      return names.isNotEmpty ? names : fallback;
    } catch (_) {
      return fallback;
    }
  }

  @override
  void dispose() {
    for (final c in _texts.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, String> _collect() {
    // 公差尺寸字段：保存时统一归一化（对齐 PC 端），无论用户是否失焦，
    // 保证保存的一定是规范值（如 2*6 → 2 × 6）。
    String norm(String raw) {
      final t = raw.trim();
      if (t.isEmpty) return '';
      final p = parseSpecText(t);
      return (p.display.isNotEmpty && p.kind != SpecKind.text) ? p.display : t;
    }

    return {
      'customer': _customer.trim(),
      'externalId': _texts['externalId']!.text.trim(),
      'customerInventoryCode': _texts['customerInventoryCode']!.text.trim(),
      'name': norm(_nameValue),
      'headType': _headType.trim(),
      // 主表 punch 列退役：只保留「无=无需冲头 / 空=未选择」，冲头源在关联表（对齐 PC 端）。
      'punch': _punchNames.contains('无') ? '无' : '',
      'threadType': _threadType.trim(),
      'die': _dieNames.isEmpty ? '' : _dieNames.join(', '),
      'headSize': norm(_toleranceValues['headSize']!),
      'headHeight': norm(_toleranceValues['headHeight']!),
      'length': norm(_toleranceValues['length']!),
      'threadDiameter': norm(_toleranceValues['threadDiameter']!),
      'shankLength': norm(_toleranceValues['shankLength']!),
      'wireMaterial': _wireMaterial.trim(),
      'plating': _plating.trim(),
      'remark': _texts['remark']!.text.trim(),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: TDNavBar(
        title: _isEdit ? '编辑螺丝规格' : '添加螺丝规格',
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
              SpecInputField(
                label: '螺丝名称 *',
                hint: '如 4.2 X 13',
                initialValue: _nameValue,
                onChanged: (v) => setState(() => _nameValue = v),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? '请输入螺丝名称'
                    : null,
              ),
              _toleranceField('headSize'),
              _toleranceField('headHeight'),
              _toleranceField('length'),
              _toleranceField('threadDiameter'),
              _toleranceField('shankLength'),
              _textField(_texts['externalId']!, label: '外部ID', hint: '如 A-001'),
              _textField(_texts['customerInventoryCode']!, label: '客户库存码', hint: '客户方物料码（选填）'),
            ]),
            const SizedBox(height: 10),
            _fieldCard([
              _preOptionPicker('headType', '螺丝头型', _headType, (v) =>
                  setState(() => _headType = v), _headTypeOptions),
              _preOptionPicker('threadType', '牙型', _threadType, (v) =>
                  setState(() => _threadType = v), _threadTypeOptions),
              _preOptionPicker('wireMaterial', '线材', _wireMaterial, (v) =>
                  setState(() => _wireMaterial = v), _wireMaterialOptions),
              _preOptionPicker('plating', '电镀', _plating, (v) =>
                  setState(() => _plating = v), _platingOptions),
              _preOptionPicker('customer', '客户名', _customer, (v) =>
                  setState(() => _customer = v), _customerOptions),
            ]),
            const SizedBox(height: 10),
            _fieldCard([
              _punchPicker(),
              _diePicker(),
            ]),
            const SizedBox(height: 10),
            _fieldCard([
              _textField(_texts['remark']!, label: '备注', hint: '选填', multiline: true),
            ]),
            const SizedBox(height: 12),
            _DuplicateBanner(candidate: _collect(), isEdit: _isEdit,
                existingId: _isEdit ? '${widget.existing?['id'] ?? ''}' : null),
            const SizedBox(height: 16),
            TDButton(
              text: _isEdit ? '保存修改' : '保存',
              type: TDButtonType.fill,
              theme: TDButtonTheme.primary,
              size: TDButtonSize.large,
              isBlock: true,
              height: 48,
              disabled: _submitting,
              onTap: _submit,
              child: _submitting
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: kBg),
                        ),
                        const SizedBox(width: 8),
                        TDText('保存中…',
                            style:
                                TextStyle(fontSize: 16, color: kBg)),
                      ],
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  /// 公差尺寸字段：使用公差虚拟键盘，输入即归一。
  Widget _toleranceField(String key) {
    return SpecInputField(
      label: _toleranceLabels[key]!,
      hint: _toleranceHints[key],
      initialValue: _toleranceValues[key],
      onChanged: (v) => setState(() => _toleranceValues[key] = v),
    );
  }

  Widget _preOptionPicker(
    String key,
    String label,
    String value,
    ValueChanged<String> onChanged,
    List<String> options,
  ) {
    return SearchablePickerField(
      displayText: value,
      items: options,
      allowCreate: true,
      labelText: label,
      hintText: '选择历史$label或输入新值',
      onSelected: onChanged,
    );
  }

  /// 冲头显示文本（名称 规格 材质）。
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

  /// 冲头唯一键（名称 规格）：材质不作为唯一标识，材质不同视为同一冲头。
  /// 用于选择器 valueOf 与关联匹配（对齐 PC 端、_findPunchIdsByNames）。
  String _punchKey(dynamic d) {
    final row = (d as Map?) ?? const {};
    final name = '${row['name'] ?? ''}'.trim();
    final spec = '${row['spec'] ?? ''}'.trim();
    final base = name.isEmpty ? '${row['id'] ?? ''}' : name;
    if (spec.isEmpty) return base;
    return '$base $spec';
  }

  Widget _punchPicker() {
    final display = _punchNames.join('、');
    return MultiSearchablePickerField(
      displayText: display,
      items: _punches,
      labelOf: _punchLabel,
      searchTextOf: (d) {
        final row = (d as Map?) ?? const {};
        return '${row['name'] ?? ''} ${row['spec'] ?? ''} ${row['material'] ?? ''} ${row['id'] ?? ''}';
      },
      // 值 = 名称+规格（材质不作为唯一标识，材质不同视为同一冲头）：
      // 同名同规格不同材质的冲头是同一冲头，勾选即选中该名称+规格的所有冲头。
      valueOf: (d) => _punchKey(d),
      allowCreate: true,
      noneOption: '无',
      labelText: '冲头',
      hintText: '多选冲头，可输入新值',
      initialValue: _punchNames,
      onChanged: (v) => setState(() => _punchNames = v),
      // 搜索兼容简写↔全写 + 模糊包含：搜「20」「20P」「M20」「JMP」均能命中「JMP M20」。
      // 只比较名称字段（规格/材质不参与命中；名称本身可能是全写含空格）。
      matchFilter: (item, keyword) {
        final row = (item as Map?) ?? const {};
        final name = '${row['name'] ?? ''}'.trim();
        return punchNameContains(name, keyword);
      },
    );
  }

  /// 牙板显示文本（名称 机型 线径）。
  String _dieLabel(dynamic d) {
    final row = (d as Map?) ?? const {};
    final name = '${row['name'] ?? ''}'.trim();
    final machine = '${row['machineType'] ?? ''}'.trim();
    final wire = '${row['wireDiameter'] ?? ''}'.trim();
    final base = name.isEmpty ? '${row['id'] ?? ''}' : name;
    final parts = [if (machine.isNotEmpty) machine, if (wire.isNotEmpty) wire];
    if (parts.isEmpty) return base;
    return '$base ${parts.join(' ')}';
  }

  Widget _diePicker() {
    final display = _dieNames.join('、');
    return MultiSearchablePickerField(
      displayText: display,
      items: _dies,
      labelOf: _dieLabel,
      searchTextOf: (d) {
        final row = (d as Map?) ?? const {};
        return '${row['name'] ?? ''} ${row['machineType'] ?? ''} ${row['wireDiameter'] ?? ''} ${row['id'] ?? ''}';
      },
      // 值 = 名称+机型+线径（对齐 PC 端 dieOptions.value）：
      // 名称+机型+线径三者唯一确定一个牙板，值必须能区分，
      // 否则同名不同机型的牙板会互相勾选/取消。
      valueOf: (d) => ScrewSpecEntryService.instance
          .dieDisplayValue(((d as Map?) ?? const {}).map(
              (k, v) => MapEntry('$k', v as Object?))),
      allowCreate: true,
      noneOption: '无',
      labelText: '牙板',
      hintText: '多选牙板，可输入新值',
      initialValue: _dieNames,
      onChanged: (v) => setState(() => _dieNames = v),
      // 搜索目标：名称 + 线径（机型不参与命中）。
      matchFilter: (item, keyword) {
        final row = (item as Map?) ?? const {};
        final name = '${row['name'] ?? ''}'.trim();
        final wire = '${row['wireDiameter'] ?? ''}'.trim();
        final k = normalizeSearch(keyword);
        if (k.isEmpty) return true;
        return normalizeSearch(name).contains(k) ||
            normalizeSearch(wire).contains(k);
      },
    );
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    // 重复检测：提示不阻止
    try {
      final dup = await _detectDuplicate();
      if (dup.hasDuplicate) {
        final confirmed = await _confirmDuplicate(dup.reasons);
        if (!confirmed) return;
      }
    } catch (e) {
      _toast('重复检测失败：$e', error: true);
      return;
    }

    setState(() => _submitting = true);
    try {
      final punchNames = _punchNames.where((n) => n.trim().isNotEmpty).toList();
      final dieNames = _dieNames.where((n) => n.trim().isNotEmpty).toList();
      await ScrewSpecEntryService.instance.saveScrewSpec(
        _collect(),
        existingId: _isEdit ? '${widget.existing?['id'] ?? ''}' : null,
        punchNames: punchNames,
        dieNames: dieNames,
      );
      if (!mounted) return;
      _toast(_isEdit ? '规格已更新' : '规格已添加');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      _toast('$e', error: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<ScrewSpecDuplicate> _detectDuplicate() async {
    final rows = await DbService.instance.rowsOf(Tables.screwSpec);
    return detectScrewSpecDuplicate(
      _collect(),
      rows,
      excludeId: _isEdit ? '${widget.existing?['id'] ?? ''}' : '',
    );
  }

  Future<bool> _confirmDuplicate(List<String> reasons) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => TDAlertDialog(
        title: '重复规格确认',
        content: '检测到与现有记录相同：\n\n${reasons.join('\n')}\n\n'
            '如果这是不同客户或不同要求的独立规格，请点「仍要保存」继续；\n'
            '如果重复了，请点「返回修改」。',
        leftBtn: TDDialogButtonOptions(
          title: '返回修改',
          theme: TDButtonTheme.defaultTheme,
          action: () => Navigator.of(ctx).pop(false),
        ),
        rightBtn: TDDialogButtonOptions(
          title: '仍要保存',
          theme: TDButtonTheme.primary,
          action: () => Navigator.of(ctx).pop(true),
        ),
      ),
    );
    return ok ?? false;
  }

  void _toast(String msg, {bool error = false}) {
    if (error) {
      TDToast.showFail(msg, context: context);
    } else {
      TDToast.showText(msg, context: context);
    }
  }

  Widget _fieldCard(List<Widget> fields) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kBorder),
      ),
      child: Column(
        children: [
          for (var i = 0; i < fields.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            fields[i],
          ],
        ],
      ),
    );
  }

  Widget _textField(
    TextEditingController c, {
    required String label,
    String? hint,
    bool multiline = false,
  }) {
    return TDInput(
      controller: c,
      leftLabel: label,
      leftLabelStyle: TextStyle(color: kTextDim, fontSize: 14),
      hintText: hint,
      hintTextStyle: TextStyle(color: kTextDim),
      textStyle: TextStyle(color: kText),
      backgroundColor: Colors.transparent,
      maxLines: multiline ? 3 : 1,
      inputType: multiline ? TextInputType.multiline : TextInputType.text,
      showBottomDivider: false,
      // 点击输入框外部（选择器/空白处）时收起焦点与键盘。
      onTapOutside: (_) =>
          FocusManager.instance.primaryFocus?.unfocus(),
    );
  }
}

/// 重复检测横幅：进入页面时检测一次；表单内容变化后轻量防抖再检测
/// （不随击键实时查库，避免卡顿）。提交时的检测由页面另行执行。
class _DuplicateBanner extends StatefulWidget {
  final Map<String, String> candidate;
  final bool isEdit;
  final String? existingId;
  const _DuplicateBanner({
    required this.candidate,
    required this.isEdit,
    this.existingId,
  });

  @override
  State<_DuplicateBanner> createState() => _DuplicateBannerState();
}

class _DuplicateBannerState extends State<_DuplicateBanner> {
  late Future<ScrewSpecDuplicate> _future;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _future = _buildFuture();
  }

  @override
  void didUpdateWidget(_DuplicateBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 父级重建复用 Element，initState 不重跑；candidate 变化后旧 future 的
    // 结果已过期（假阳性滞留/新重复不出现），需重新检测。防抖避免父级
    // 高频重建时频繁查库。
    if (!_sameCandidate(oldWidget.candidate, widget.candidate) ||
        oldWidget.isEdit != widget.isEdit ||
        oldWidget.existingId != widget.existingId) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 400), () {
        if (!mounted) return; // 防抖回调晚于 dispose 时不再 setState
        setState(() => _future = _buildFuture());
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  bool _sameCandidate(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (b[e.key] != e.value) return false;
    }
    return true;
  }

  Future<ScrewSpecDuplicate> _buildFuture() async {
    final rows = await DbService.instance.rowsOf(Tables.screwSpec);
    return detectScrewSpecDuplicate(
      widget.candidate,
      rows,
      excludeId: widget.isEdit ? (widget.existingId ?? '') : '',
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ScrewSpecDuplicate>(
      future: _future,
      builder: (context, snap) {
        final dup = snap.data;
        if (dup == null || !dup.hasDuplicate) {
          return const SizedBox.shrink();
        }
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: kWarn.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: kWarn.withValues(alpha: 0.4)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded, color: kWarn, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '检测到 ${dup.reasons.length} 处重复，保存前请确认',
                  style: TextStyle(color: kWarn, fontSize: 13),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
