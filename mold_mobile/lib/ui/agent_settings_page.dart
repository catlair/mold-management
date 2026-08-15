/// AI 助手设置页：配置 OpenAI 兼容接口（地址/模型/API Key）。
/// 默认值来自构建注入；修改后存 shared_preferences（用户配置优先）。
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

  @override
  void initState() {
    super.initState();
    _endpoint = TextEditingController();
    _model = TextEditingController();
    _apiKey = TextEditingController();
    _load();
  }

  Future<void> _load() async {
    final config = await AgentConfigStore.instance.load();
    if (!mounted) return;
    setState(() {
      _endpoint.text = config.endpoint;
      _model.text = config.model;
      _apiKey.text = config.apiKey;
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

  Future<void> _save() async {
    setState(() => _saving = true);
    await AgentConfigStore.instance.save(AgentConfig(
      endpoint: _endpoint.text.trim(),
      model: _model.text.trim(),
      apiKey: _apiKey.text.trim(),
    ));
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
      content: Text('已恢复为构建内置配置'),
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
                    '支持任意 OpenAI 兼容接口（如 DeepSeek、智谱、OpenCode Zen 等）。'
                    '填写接口地址（含 /v1）、模型名与 API Key。内置配置在构建时注入，'
                    '此处修改将优先生效。',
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
                        _field(_endpoint, label: '接口地址',
                            hint: 'https://api.deepseek.com/v1'),
                        const SizedBox(height: 14),
                        _field(_model, label: '模型名称',
                            hint: 'deepseek-chat'),
                        const SizedBox(height: 14),
                        _field(_apiKey, label: 'API Key', obscure: true,
                            hint: 'sk-…'),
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
                  child: const Text('恢复内置默认配置',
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
