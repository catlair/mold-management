/// AI 助手设置页：选择内置服务商（对齐 PC 端 builtin_agent_providers）
/// 或填写自定义 OpenAI 兼容接口（地址/模型/API Key）。
library;

import 'package:flutter/material.dart';

import '../services/agent_config.dart';
import 'theme.dart';

class AgentSettingsPage extends StatefulWidget {
  const AgentSettingsPage({super.key});

  @override
  State<AgentSettingsPage> createState() => _AgentSettingsPageState();
}

class _AgentSettingsPageState extends State<AgentSettingsPage> {
  late final TextEditingController _endpoint;
  late final TextEditingController _model;
  late final TextEditingController _apiKey;
  bool _loading = true;
  bool _saving = false;

  /// 当前选中的内置预设（null = 自定义）。
  String? _presetId;
  AgentPreset? get _preset {
    if (_presetId == null) return null;
    for (final p in kAgentPresets) {
      if (p.id == _presetId) return p;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _endpoint = TextEditingController();
    _model = TextEditingController();
    _apiKey = TextEditingController();
    _load();
  }

  Future<void> _load() async {
    final prefs = await AgentConfigStore.instance.load();
    if (!mounted) return;
    setState(() {
      _endpoint.text = prefs.endpoint;
      _model.text = prefs.model;
      _apiKey.text = prefs.apiKey;
      // 匹配内置预设（endpoint+model 一致则视为选中该预设）
      String? match;
      for (final p in kAgentPresets) {
        if (p.endpoint == prefs.endpoint) {
          match = p.id;
          break;
        }
      }
      _presetId = match;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _model.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  void _onPresetSelected(String? id) {
    setState(() {
      _presetId = id;
      if (id != null) {
        for (final p in kAgentPresets) {
          if (p.id == id) {
            _endpoint.text = p.endpoint;
            _model.text = p.model;
            if (p.needsApiKey && _apiKey.text.isEmpty) {
              // 保留已有 key
            }
            if (!p.needsApiKey) {
              _apiKey.clear();
            }
            break;
          }
        }
      }
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final preset = _preset;
    if (preset != null) {
      await AgentConfigStore.instance.savePreset(
        preset.id,
        model: _model.text.trim(),
        apiKey: _apiKey.text.trim(),
      );
    } else {
      await AgentConfigStore.instance.save(AgentConfig(
        endpoint: _endpoint.text.trim(),
        model: _model.text.trim(),
        apiKey: _apiKey.text.trim(),
        needsApiKey: true,
      ));
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('配置已保存'),
      backgroundColor: kSurface,
    ));
  }

  Future<void> _restoreDefault() async {
    await AgentConfigStore.instance.clearCustom();
    await _load();
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('已恢复为默认（OpenCode Zen 免费版）'),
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
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: kSurface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    '默认使用 OpenCode Zen 免费版（无需 API Key）。'
                    '也可选择其他内置服务商（需填写 Key）或填写自定义 OpenAI 兼容接口。'
                    '配置保存在本机，可随时切换。',
                    style: TextStyle(color: kTextDim, fontSize: 12.5, height: 1.5),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        DropdownButtonFormField<String?>(
                          initialValue: _presetId,
                          isExpanded: true,
                          style: const TextStyle(color: kText),
                          dropdownColor: kSurface,
                          decoration: const InputDecoration(
                              labelText: '内置服务商'),
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('自定义接口'),
                            ),
                            ...kAgentPresets.map((p) =>
                                DropdownMenuItem<String?>(
                                  value: p.id,
                                  child: Text(
                                      '${p.label}${p.needsApiKey ? '' : ' · 免费'}'),
                                )),
                          ],
                          onChanged: _onPresetSelected,
                        ),
                        const SizedBox(height: 14),
                        _field(_endpoint, label: '接口地址',
                            hint: 'https://opencode.ai/zen/v1/chat/completions'),
                        const SizedBox(height: 14),
                        _field(_model, label: '模型名称',
                            hint: 'deepseek-v4-flash-free'),
                        const SizedBox(height: 14),
                        _field(_apiKey, label: 'API Key（选填）',
                            obscure: true, hint: 'sk-…'),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: kPrimary,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Text('保存配置', style: TextStyle(fontSize: 16)),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _restoreDefault,
                  child: const Text('恢复默认（OpenCode Zen 免费版）',
                      style: TextStyle(color: kTextDim)),
                ),
              ],
            ),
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
}
