/// AI 助手配置（OpenAI 兼容接口）。
/// 默认值经 --dart-define 注入（与 Supabase 相同方式）；用户可在 App 内修改，
/// 修改后存 shared_preferences，优先使用本地配置。
library;

import 'package:shared_preferences/shared_preferences.dart';

/// 默认 API 地址（构建时经 --dart-define=AGENT_ENDPOINT 注入）。
const String kBuiltInAgentEndpoint = String.fromEnvironment('AGENT_ENDPOINT');

/// 默认模型（构建时经 --dart-define=AGENT_MODEL 注入）。
const String kBuiltInAgentModel = String.fromEnvironment('AGENT_MODEL');

/// 默认 API Key（构建时经 --dart-define=AGENT_API_KEY 注入）。
const String kBuiltInAgentApiKey = String.fromEnvironment('AGENT_API_KEY');

class AgentConfig {
  final String endpoint;
  final String model;
  final String apiKey;
  const AgentConfig({this.endpoint = '', this.model = '', this.apiKey = ''});

  bool get isConfigured => endpoint.isNotEmpty && model.isNotEmpty;

  AgentConfig copyWith({String? endpoint, String? model, String? apiKey}) =>
      AgentConfig(
        endpoint: endpoint ?? this.endpoint,
        model: model ?? this.model,
        apiKey: apiKey ?? this.apiKey,
      );
}

class AgentConfigStore {
  AgentConfigStore._();
  static final AgentConfigStore instance = AgentConfigStore._();

  static const _kEndpoint = 'agent.endpoint';
  static const _kModel = 'agent.model';
  static const _kApiKey = 'agent.apiKey';

  Future<AgentConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AgentConfig(
      endpoint: prefs.getString(_kEndpoint) ?? kBuiltInAgentEndpoint,
      model: prefs.getString(_kModel) ?? kBuiltInAgentModel,
      apiKey: prefs.getString(_kApiKey) ?? kBuiltInAgentApiKey,
    );
  }

  Future<void> save(AgentConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kEndpoint, config.endpoint);
    await prefs.setString(_kModel, config.model);
    await prefs.setString(_kApiKey, config.apiKey);
  }

  Future<void> clearCustom() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kEndpoint);
    await prefs.remove(_kModel);
    await prefs.remove(_kApiKey);
  }
}
