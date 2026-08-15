/// AI 助手配置：内置服务商预设（对齐 PC 端 builtin_agent_providers）
/// + 自定义 OpenAI 兼容配置。默认使用 OpenCode Zen 免费版（无需 Key）。
///
/// 优先级：App 内修改（shared_preferences） > 构建注入（--dart-define） > 内置默认。
library;

import 'package:shared_preferences/shared_preferences.dart';

/// OpenCode Zen 网关地址（免费版/需 Key 版共用，对齐 PC 端 OPENCODE_ZEN_BASE）。
const String kOpenCodeZenBase = 'https://opencode.ai/zen/v1';

/// 内置服务商预设（对齐 PC 端 builtin_agent_providers）。
class AgentPreset {
  final String id;
  final String label;
  final String endpoint;
  final String model;
  final bool needsApiKey;
  final String protocol;
  const AgentPreset({
    required this.id,
    required this.label,
    required this.endpoint,
    required this.model,
    required this.needsApiKey,
    this.protocol = 'openai',
  });
}

const List<AgentPreset> kAgentPresets = [
  AgentPreset(
    id: 'opencode-zen-free',
    label: 'OpenCode Zen（免费）',
    endpoint: '$kOpenCodeZenBase/chat/completions',
    model: 'deepseek-v4-flash-free',
    needsApiKey: false,
  ),
  AgentPreset(
    id: 'opencode-zen',
    label: 'OpenCode Zen（需 Key）',
    endpoint: '$kOpenCodeZenBase/chat/completions',
    model: 'deepseek-v4-flash',
    needsApiKey: true,
  ),
  AgentPreset(
    id: 'deepseek',
    label: 'DeepSeek',
    endpoint: 'https://api.deepseek.com/v1/chat/completions',
    model: 'deepseek-chat',
    needsApiKey: true,
  ),
  AgentPreset(
    id: 'openai',
    label: 'OpenAI',
    endpoint: 'https://api.openai.com/v1/chat/completions',
    model: 'gpt-4.1-mini',
    needsApiKey: true,
  ),
  AgentPreset(
    id: 'glm',
    label: '智谱 GLM',
    endpoint: 'https://open.bigmodel.cn/api/paas/v4/chat/completions',
    model: 'glm-4-flash-250414',
    needsApiKey: true,
  ),
  AgentPreset(
    id: 'qwen',
    label: '通义千问',
    endpoint: 'https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions',
    model: 'qwen-plus',
    needsApiKey: true,
  ),
];

/// 构建注入的默认配置（可选，空则用内置 Zen 免费版）。
const String kBuiltInAgentEndpoint = String.fromEnvironment('AGENT_ENDPOINT');
const String kBuiltInAgentModel = String.fromEnvironment('AGENT_MODEL');
const String kBuiltInAgentApiKey = String.fromEnvironment('AGENT_API_KEY');

/// 是否为内置 Zen 网关（用于多协议路由判断；移动端仅实现 OpenAI 协议，
/// 标记保留便于后续扩展）。
String zenBaseOf(String endpoint) =>
    endpoint.contains('opencode.ai/zen') ? kOpenCodeZenBase : '';

class AgentConfig {
  final String endpoint;
  final String model;
  final String apiKey;
  /// 是否需要 Key 提示（内置预设决定；自定义始终需要）。
  final bool needsApiKey;
  const AgentConfig({
    this.endpoint = '',
    this.model = '',
    this.apiKey = '',
    this.needsApiKey = true,
  });

  bool get isConfigured => endpoint.isNotEmpty && model.isNotEmpty;
  bool get keyRequired => needsApiKey && apiKey.trim().isEmpty;

  AgentConfig copyWith({
    String? endpoint,
    String? model,
    String? apiKey,
    bool? needsApiKey,
  }) =>
      AgentConfig(
        endpoint: endpoint ?? this.endpoint,
        model: model ?? this.model,
        apiKey: apiKey ?? this.apiKey,
        needsApiKey: needsApiKey ?? this.needsApiKey,
      );
}

class AgentConfigStore {
  AgentConfigStore._();
  static final AgentConfigStore instance = AgentConfigStore._();

  static const _kEndpoint = 'agent.endpoint';
  static const _kModel = 'agent.model';
  static const _kApiKey = 'agent.apiKey';
  static const _kPresetId = 'agent.presetId';

  /// 构建注入有配置则用构建值；否则用内置 OpenCode Zen 免费版（开箱即用）。
  AgentConfig get _defaults {
    if (kBuiltInAgentEndpoint.isNotEmpty && kBuiltInAgentModel.isNotEmpty) {
      return AgentConfig(
        endpoint: kBuiltInAgentEndpoint,
        model: kBuiltInAgentModel,
        apiKey: kBuiltInAgentApiKey,
        needsApiKey: kBuiltInAgentApiKey.isEmpty,
      );
    }
    final preset = kAgentPresets.first; // opencode-zen-free
    return AgentConfig(
      endpoint: preset.endpoint,
      model: preset.model,
      needsApiKey: preset.needsApiKey,
    );
  }

  Future<AgentConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    final presetId = prefs.getString(_kPresetId);
    if (presetId != null) {
      final preset = kAgentPresets
          .where((p) => p.id == presetId)
          .toList()
          .firstOrNull;
      if (preset != null) {
        return AgentConfig(
          endpoint: preset.endpoint,
          model: prefs.getString(_kModel) ?? preset.model,
          apiKey: prefs.getString(_kApiKey) ?? '',
          needsApiKey: preset.needsApiKey,
        );
      }
    }
    return AgentConfig(
      endpoint: prefs.getString(_kEndpoint) ?? _defaults.endpoint,
      model: prefs.getString(_kModel) ?? _defaults.model,
      apiKey: prefs.getString(_kApiKey) ?? _defaults.apiKey,
      needsApiKey: _defaults.needsApiKey,
    );
  }

  Future<void> save(AgentConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kPresetId);
    await prefs.setString(_kEndpoint, config.endpoint);
    await prefs.setString(_kModel, config.model);
    await prefs.setString(_kApiKey, config.apiKey);
  }

  /// 保存为内置预设（记住预设 id，便于显示标签）。
  Future<void> savePreset(String presetId,
      {String? model, String? apiKey}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kEndpoint);
    await prefs.setString(_kPresetId, presetId);
    if (model != null) await prefs.setString(_kModel, model);
    if (apiKey != null) await prefs.setString(_kApiKey, apiKey);
  }

  Future<void> clearCustom() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kEndpoint);
    await prefs.remove(_kModel);
    await prefs.remove(_kApiKey);
    await prefs.remove(_kPresetId);
  }
}

extension _FirstOrNull on List<AgentPreset> {
  AgentPreset? get firstOrNull => isEmpty ? null : this[0];
}
