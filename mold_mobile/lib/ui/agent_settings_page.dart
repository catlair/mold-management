/// AI 助手设置页：多份配置管理（对齐 PC 端多配置可选）。
///
/// - 配置列表：切换当前启用、删除、标记；
/// - 新建配置：内置预设快捷创建，或自定义 OpenAI 兼容接口；
/// - 编辑：修改当前选中的配置（名称/接口/模型/Key）。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import '../services/agent_config.dart';
import '../services/app_log.dart';
import 'theme.dart';

class AgentSettingsPage extends StatefulWidget {
  const AgentSettingsPage({super.key});

  @override
  State<AgentSettingsPage> createState() => _AgentSettingsPageState();
}

class _AgentSettingsPageState extends State<AgentSettingsPage> {
  bool _loading = true;
  List<AgentConfig> _configs = [];
  String? _activeId;

  // 编辑面板状态
  bool _editing = false; // true = 正在编辑新建/已有配置
  bool _isNew = false;
  AgentConfig? _editingConfig;
  String? _editingPresetId;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _endpointCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _apiKeyCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController();
    _endpointCtrl = TextEditingController();
    _modelCtrl = TextEditingController();
    _apiKeyCtrl = TextEditingController();
    _load();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _endpointCtrl.dispose();
    _modelCtrl.dispose();
    _apiKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final configs = await AgentConfigStore.instance.loadAll();
    final active = await AgentConfigStore.instance.activeConfigId();
    if (!mounted) return;
    setState(() {
      _configs = configs;
      _activeId = active;
      _loading = false;
    });
  }

  void _beginNew() {
    setState(() {
      _editing = true;
      _isNew = true;
      _editingConfig = null;
      _editingPresetId = null;
      _nameCtrl.clear();
      _endpointCtrl.clear();
      _modelCtrl.clear();
      _apiKeyCtrl.clear();
    });
  }

  void _beginEdit(AgentConfig config) {
    setState(() {
      _editing = true;
      _isNew = false;
      _editingConfig = config;
      _editingPresetId = config.presetId;
      _nameCtrl.text = config.name;
      _endpointCtrl.text = config.endpoint;
      _modelCtrl.text = config.model;
      _apiKeyCtrl.text = config.apiKey;
    });
  }

  void _cancelEdit() {
    setState(() {
      _editing = false;
      _isNew = false;
      _editingConfig = null;
      _editingPresetId = null;
    });
  }

  /// 当前是否选择 OpenCode Zen 预设（模型名用下拉列表）。
  bool get _isZenPreset =>
      _editingPresetId == 'opencode-zen' || _editingPresetId == 'opencode-zen-free';

  /// 当前 Zen 预设可选的模型列表（免费版只显示免费模型，需 Key 版显示全部）。
  List<ZenModel> get _currentZenModels =>
      _editingPresetId == 'opencode-zen-free'
          ? kZenFreeModelPresets
          : kZenModelPresets;

  /// 选择内置预设（仅影响编辑面板的字段）。
  void _onPresetSelected(String? presetId) {
    setState(() {
      _editingPresetId = presetId;
      if (presetId != null) {
        for (final p in kAgentPresets) {
          if (p.id == presetId) {
            _endpointCtrl.text = p.endpoint;
            if (_isZenPreset) {
              // Zen：模型用列表第一项（免费版取第一个免费模型）
              _modelCtrl.text =
                  _currentZenModels.isNotEmpty ? _currentZenModels.first.id : p.model;
            } else {
              _modelCtrl.text = p.model;
            }
            if (!p.needsApiKey) _apiKeyCtrl.clear();
            break;
          }
        }
      }
    });
  }

  Future<void> _saveEdit() async {
    final endpoint = _endpointCtrl.text.trim();
    final model = _modelCtrl.text.trim();
    final apiKey = _apiKeyCtrl.text.trim();
    if (endpoint.isEmpty || model.isEmpty) {
      TDToast.showText('接口地址和模型名称必填', context: context);
      return;
    }
    AgentPreset? preset;
    if (_editingPresetId != null) {
      for (final p in kAgentPresets) {
        if (p.id == _editingPresetId) {
          preset = p;
          break;
        }
      }
    }
    final store = AgentConfigStore.instance;
    if (_isNew) {
      final config = AgentConfig(
        name: _nameCtrl.text.trim(),
        endpoint: endpoint,
        model: model,
        apiKey: apiKey,
        needsApiKey: preset?.needsApiKey ?? true,
        presetId: preset?.id,
        provider: preset?.provider,
      );
      await store.add(config);
    } else {
      final base = _editingConfig;
      if (base == null) return;
      await store.update(base.copyWith(
        name: _nameCtrl.text.trim(),
        endpoint: endpoint,
        model: model,
        apiKey: apiKey,
        needsApiKey: preset?.needsApiKey ?? base.needsApiKey,
        presetId: preset?.id,
        provider: preset?.provider ?? base.provider,
      ));
    }
    await _load();
    if (!mounted) return;
    setState(() {
      _editing = false;
      _isNew = false;
      _editingConfig = null;
    });
    TDToast.showText('配置已保存', context: context);
  }

  Future<void> _activate(String id) async {
    await AgentConfigStore.instance.setActiveConfig(id);
    await _load();
    if (!mounted) return;
    TDToast.showText('已切换为当前使用的配置', context: context);
  }

  Future<void> _remove(AgentConfig config) async {
    await showDialog(
      context: context,
      builder: (ctx) => TDConfirmDialog(
        title: '删除配置',
        content: '确定删除配置「${config.displayName}」吗？',
        buttonText: '删除',
        showCloseButton: true,
        action: () {
          Navigator.pop(ctx);
          _doRemove(config);
        },
      ),
    );
  }

  Future<void> _doRemove(AgentConfig config) async {
    await AgentConfigStore.instance.remove(config.id);
    await _load();
  }

  Future<void> _restoreDefault() async {
    await AgentConfigStore.instance.restoreDefault();
    await _load();
    if (!mounted) return;
    TDToast.showText('已恢复默认配置（OpenCode Zen 免费版）', context: context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: TDNavBar(
        title: 'AI 服务配置',
        backgroundColor: kSurface,
        titleColor: kText,
        backIconColor: kText,
        useDefaultBack: true,
      ),
      body: _loading
          ? const Center(child: TDLoading(size: TDLoadingSize.small))
          : (_editing ? _buildEditor() : _buildList()),
    );
  }

  /// 配置列表页。
  Widget _buildList() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: kSurface,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            '可维护多份 AI 服务配置（内置服务商或自定义接口），'
            '对话时使用「当前使用」的那份。配置保存在本机，可随时切换。',
            style: TextStyle(color: kTextDim, fontSize: 12.5, height: 1.5),
          ),
        ),
        const SizedBox(height: 12),
        TDCellGroup(
          theme: TDCellGroupTheme.cardTheme,
          cells: [
            for (final config in _configs)
              TDCell(
                leftIconWidget: Icon(
                  config.id == _activeId
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: config.id == _activeId ? kPrimary : kTextDim,
                  size: 22,
                ),
                title: config.displayName,
                description: '${config.model}${config.keyRequired ? ' · 需 Key' : ''}',
                noteWidget: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (config.id != _activeId)
                      TDButton(
                        text: '使用',
                        type: TDButtonType.text,
                        theme: TDButtonTheme.primary,
                        size: TDButtonSize.small,
                        onTap: () => _activate(config.id),
                      ),
                    IconButton(
                      tooltip: '编辑',
                      icon: Icon(Icons.edit_outlined, color: kTextDim, size: 20),
                      onPressed: () => _beginEdit(config),
                    ),
                    IconButton(
                      tooltip: '删除',
                      icon: Icon(Icons.delete_outline, color: kTextDim, size: 20),
                      onPressed: _configs.length > 1
                          ? () => _remove(config)
                          : null,
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: TDButton(
            text: '新建配置',
            icon: Icons.add,
            type: TDButtonType.outline,
            theme: TDButtonTheme.primary,
            onTap: _beginNew,
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: TDButton(
            text: '恢复默认（OpenCode Zen 免费版）',
            type: TDButtonType.text,
            theme: TDButtonTheme.defaultTheme,
            onTap: _restoreDefault,
          ),
        ),
        const SizedBox(height: 16),
        TDDivider(height: 1, color: kBorder),
        const SizedBox(height: 8),
        Center(
          child: TDButton(
            text: '查看错误日志',
            icon: Icons.bug_report_outlined,
            type: TDButtonType.text,
            theme: TDButtonTheme.defaultTheme,
            size: TDButtonSize.small,
            onTap: _showErrorLog,
          ),
        ),
      ],
    );
  }

  /// 查看错误日志（弹窗展示，可复制）。
  Future<void> _showErrorLog() async {
    final log = await AppLog.instance.readAll();
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('错误日志'),
        content: SizedBox(
          width: double.maxFinite,
          height: 320,
          child: SingleChildScrollView(
            child: SelectableText(
              log,
              style: TextStyle(color: kText, fontSize: 12, height: 1.5),
            ),
          ),
        ),
        actions: [
          TDButton(
            text: '清空',
            type: TDButtonType.text,
            theme: TDButtonTheme.defaultTheme,
            onTap: () async {
              await AppLog.instance.clear();
              if (ctx.mounted) Navigator.pop(ctx);
            },
          ),
          TDButton(
            text: '关闭',
            type: TDButtonType.text,
            theme: TDButtonTheme.defaultTheme,
            onTap: () => Navigator.pop(ctx),
          ),
          TDButton(
            text: '复制日志',
            type: TDButtonType.fill,
            theme: TDButtonTheme.primary,
            size: TDButtonSize.small,
                        onTap: () async {
              await Clipboard.setData(ClipboardData(text: log));
              if (!ctx.mounted) return;
              TDToast.showText('日志已复制', context: ctx);
            },
          ),
        ],
      ),
    );
  }

  /// 新建/编辑配置表单。
  Widget _buildEditor() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 0, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: Text(_isNew ? '新建配置' : '编辑配置',
                      style: TextStyle(
                          color: kText, fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<String?>(
                  initialValue: _editingPresetId,
                  isExpanded: true,
                  style: TextStyle(color: kText),
                  dropdownColor: kSurface,
                  decoration: const InputDecoration(labelText: '内置服务商'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('自定义接口'),
                    ),
                    ...kAgentPresets.map((p) => DropdownMenuItem<String?>(
                          value: p.id,
                          child: Text(
                              '${p.label}${p.needsApiKey ? '' : ' · 免费'}'),
                        )),
                  ],
                  onChanged: _onPresetSelected,
                ),
                const SizedBox(height: 14),
                _field(_nameCtrl,
                    label: '名称', hint: '选填，例如：Zen 免费版'),
                _field(_endpointCtrl,
                    label: '接口地址',
                    hint: 'https://opencode.ai/zen/v1/chat/completions'),
                if (_isZenPreset)
                  // key 确保切换预设时下拉重建，避免 initialValue 不更新
                  KeyedSubtree(
                    key: ValueKey('zen-model-$_editingPresetId'),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 14),
                      child: _zenModelSelector(),
                    ),
                  )
                else
                  _field(_modelCtrl, label: '模型名称', hint: 'deepseek-v4-flash-free'),
                _field(_apiKeyCtrl,
                    label: 'API Key', obscure: true, hint: 'sk-…（选填）'),
                const SizedBox(height: 10),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: TDButton(
            text: '保存配置',
            type: TDButtonType.fill,
            theme: TDButtonTheme.primary,
            size: TDButtonSize.large,
            onTap: _saveEdit,
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: TDButton(
            text: '取消',
            type: TDButtonType.text,
            theme: TDButtonTheme.defaultTheme,
            onTap: _cancelEdit,
          ),
        ),
      ],
    );
  }

  Widget _field(
    TextEditingController c, {
    required String label,
    String? hint,
    bool obscure = false,
  }) {
    return TDInput(
      controller: c,
      leftLabel: label,
      hintText: hint,
      obscureText: obscure,
      needClear: true,
      backgroundColor: Colors.transparent,
      textStyle: TextStyle(color: kText),
      hintTextStyle: TextStyle(color: kTextDim),
      cursorColor: kPrimary,
      leftLabelStyle: TextStyle(color: kTextDim, fontSize: 14),
    );
  }

  /// OpenCode Zen 模型下拉选择器（可搜索，免费版只列免费模型）。
  Widget _zenModelSelector() {
    return DropdownButtonFormField<String>(
      initialValue: _modelCtrl.text,
      isExpanded: true,
      style: TextStyle(color: kText),
      dropdownColor: kSurface,
      decoration: const InputDecoration(labelText: '模型名称'),
      items: [
        for (final m in _currentZenModels)
          DropdownMenuItem<String>(
            value: m.id,
            child: Row(
              children: [
                Expanded(
                  child: Text('${m.label}${m.free ? ' · 免费' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: kText, fontSize: 14)),
                ),
                const SizedBox(width: 8),
                Text(m.id,
                    style: TextStyle(color: kTextDim, fontSize: 11)),
              ],
            ),
          ),
      ],
      onChanged: (value) {
        if (value != null) {
          setState(() => _modelCtrl.text = value);
        }
      },
    );
  }
}

