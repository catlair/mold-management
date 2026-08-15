/// AI 助手设置页：多份配置管理（对齐 PC 端多配置可选）。
///
/// - 配置列表：切换当前启用、删除、标记；
/// - 新建配置：内置预设快捷创建，或自定义 OpenAI 兼容接口；
/// - 编辑：修改当前选中的配置（名称/接口/模型/Key）。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('接口地址和模型名称必填'),
        backgroundColor: kSurface,
      ));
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
      ));
    }
    await _load();
    if (!mounted) return;
    setState(() {
      _editing = false;
      _isNew = false;
      _editingConfig = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('配置已保存'),
      backgroundColor: kSurface,
    ));
  }

  Future<void> _activate(String id) async {
    await AgentConfigStore.instance.setActiveConfig(id);
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('已切换为当前使用的配置'),
      backgroundColor: kSurface,
    ));
  }

  Future<void> _remove(AgentConfig config) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('删除配置'),
        content: Text('确定删除配置「${config.displayName}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消', style: TextStyle(color: kTextDim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除', style: TextStyle(color: kWarn)),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await AgentConfigStore.instance.remove(config.id);
    await _load();
  }

  Future<void> _restoreDefault() async {
    await AgentConfigStore.instance.restoreDefault();
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('已恢复默认配置（OpenCode Zen 免费版）'),
      backgroundColor: kSurface,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(title: const Text('AI 服务配置')),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: kPrimary))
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
          child: const Text(
            '可维护多份 AI 服务配置（内置服务商或自定义接口），'
            '对话时使用「当前使用」的那份。配置保存在本机，可随时切换。',
            style: TextStyle(color: kTextDim, fontSize: 12.5, height: 1.5),
          ),
        ),
        const SizedBox(height: 12),
        for (final config in _configs)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(
                config.id == _activeId
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                color: config.id == _activeId ? kPrimary : kTextDim,
              ),
              title: Text(
                config.displayName,
                style: const TextStyle(
                    color: kText, fontSize: 14.5, fontWeight: FontWeight.w600),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '${config.model}${config.keyRequired ? ' · 需 Key' : ''}',
                  style: const TextStyle(color: kTextDim, fontSize: 12),
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (config.id != _activeId)
                    TextButton(
                      onPressed: () => _activate(config.id),
                      child: const Text('使用', style: TextStyle(color: kPrimary)),
                    ),
                  IconButton(
                    tooltip: '编辑',
                    icon: const Icon(Icons.edit_outlined, color: kTextDim, size: 20),
                    onPressed: () => _beginEdit(config),
                  ),
                  IconButton(
                    tooltip: '删除',
                    icon: const Icon(Icons.delete_outline, color: kTextDim, size: 20),
                    onPressed: _configs.length > 1
                        ? () => _remove(config)
                        : null,
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: _beginNew,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            backgroundColor: kSurface,
            foregroundColor: kPrimary,
          ),
          icon: const Icon(Icons.add),
          label: const Text('新建配置', style: TextStyle(fontSize: 15)),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _restoreDefault,
          child: const Text('恢复默认（OpenCode Zen 免费版）',
              style: TextStyle(color: kTextDim)),
        ),
        const SizedBox(height: 16),
        const Divider(color: kBorder, height: 1),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: _showErrorLog,
          icon: const Icon(Icons.bug_report_outlined, color: kTextDim, size: 18),
          label: const Text('查看错误日志',
              style: TextStyle(color: kTextDim, fontSize: 13)),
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
              style: const TextStyle(color: kText, fontSize: 12, height: 1.5),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await AppLog.instance.clear();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('清空', style: TextStyle(color: kTextDim)),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
            },
            child: const Text('关闭', style: TextStyle(color: kTextDim)),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: log));
              if (!ctx.mounted) return;
              ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                content: Text('日志已复制'),
                backgroundColor: kSurface,
              ));
            },
            style: FilledButton.styleFrom(backgroundColor: kPrimary),
            child: const Text('复制日志', style: TextStyle(color: Colors.white)),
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
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_isNew ? '新建配置' : '编辑配置',
                    style: const TextStyle(
                        color: kText, fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 14),
                DropdownButtonFormField<String?>(
                  initialValue: _editingPresetId,
                  isExpanded: true,
                  style: const TextStyle(color: kText),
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
                _field(_nameCtrl, label: '名称（选填）', hint: '例如：Zen 免费版'),
                const SizedBox(height: 14),
                _field(_endpointCtrl, label: '接口地址',
                    hint: 'https://opencode.ai/zen/v1/chat/completions'),
                const SizedBox(height: 14),
                if (_isZenPreset)
                  // key 确保切换预设时下拉重建，避免 initialValue 不更新
                  KeyedSubtree(
                    key: ValueKey('zen-model-${_editingPresetId}'),
                    child: _zenModelSelector(),
                  )
                else
                  _field(_modelCtrl, label: '模型名称',
                      hint: 'deepseek-v4-flash-free'),
                const SizedBox(height: 14),
                _field(_apiKeyCtrl, label: 'API Key（选填）', obscure: true, hint: 'sk-…'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _saveEdit,
          style: FilledButton.styleFrom(
            backgroundColor: kPrimary,
            minimumSize: const Size.fromHeight(48),
          ),
          child: const Text('保存配置', style: TextStyle(fontSize: 16)),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _cancelEdit,
          child: const Text('取消', style: TextStyle(color: kTextDim)),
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
    return TextFormField(
      controller: c,
      style: const TextStyle(color: kText),
      obscureText: obscure,
      decoration: InputDecoration(labelText: label, hintText: hint),
    );
  }

  /// OpenCode Zen 模型下拉选择器（可搜索，免费版只列免费模型）。
  Widget _zenModelSelector() {
    return DropdownButtonFormField<String>(
      initialValue: _modelCtrl.text,
      isExpanded: true,
      style: const TextStyle(color: kText),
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
                      style: const TextStyle(color: kText, fontSize: 14)),
                ),
                const SizedBox(width: 8),
                Text(m.id,
                    style: const TextStyle(color: kTextDim, fontSize: 11)),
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
