/// AI 助手配置：多份配置（对齐 PC 端 builtin_agent_providers + 自定义）。
///
/// 结构：一份份 AgentConfig 保存为配置列表，当前使用其中一份。
/// 内置预设（kAgentPresets）作为「快捷模板」可直接创建配置；
/// 自定义接口可自由填写。默认创建 OpenCode Zen 免费版配置（无需 Key）。
///
/// 优先级：App 内配置列表（shared_preferences） > 构建注入（--dart-define） > 内置默认。
library;

import 'dart:convert';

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
  const AgentPreset({
    required this.id,
    required this.label,
    required this.endpoint,
    required this.model,
    required this.needsApiKey,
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

/// 一份 AI 服务配置（一份配置 = 一个服务商/自定义接口）。
class AgentConfig {
  final String id;
  final String name; // 展示名（用户可改）
  final String endpoint;
  final String model;
  final String apiKey;
  /// 是否需要 Key 提示（内置预设决定；自定义始终需要）。
  final bool needsApiKey;
  /// 关联的内置预设 id（可选，用于识别是否为预设）。
  final String? presetId;
  const AgentConfig({
    this.id = '',
    this.name = '',
    this.endpoint = '',
    this.model = '',
    this.apiKey = '',
    this.needsApiKey = true,
    this.presetId,
  });

  bool get isConfigured => endpoint.isNotEmpty && model.isNotEmpty;
  bool get keyRequired => needsApiKey && apiKey.trim().isEmpty;

  String get displayName {
    if (name.trim().isNotEmpty) return name.trim();
    if (presetId != null) {
      for (final p in kAgentPresets) {
        if (p.id == presetId) return p.label;
      }
    }
    return model.isEmpty ? '未命名配置' : model;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'endpoint': endpoint,
        'model': model,
        'apiKey': apiKey,
        'needsApiKey': needsApiKey,
        'presetId': presetId,
      };

  static AgentConfig fromJson(Map<String, dynamic> json) => AgentConfig(
        id: '${json['id'] ?? ''}',
        name: '${json['name'] ?? ''}',
        endpoint: '${json['endpoint'] ?? ''}',
        model: '${json['model'] ?? ''}',
        apiKey: '${json['apiKey'] ?? ''}',
        needsApiKey: json['needsApiKey'] == true,
        presetId: json['presetId'] as String?,
      );

  AgentConfig copyWith({
    String? id,
    String? name,
    String? endpoint,
    String? model,
    String? apiKey,
    bool? needsApiKey,
    String? presetId,
  }) =>
      AgentConfig(
        id: id ?? this.id,
        name: name ?? this.name,
        endpoint: endpoint ?? this.endpoint,
        model: model ?? this.model,
        apiKey: apiKey ?? this.apiKey,
        needsApiKey: needsApiKey ?? this.needsApiKey,
        presetId: presetId ?? this.presetId,
      );
}

class AgentConfigStore {
  AgentConfigStore._();
  static final AgentConfigStore instance = AgentConfigStore._();

  static const _kConfigs = 'agent.configs.v1';
  static const _kActive = 'agent.activeConfigId';

  /// 默认配置（构建注入优先；否则内置 Zen 免费版）。
  AgentConfig get _defaultConfig {
    if (kBuiltInAgentEndpoint.isNotEmpty && kBuiltInAgentModel.isNotEmpty) {
      return AgentConfig(
        id: 'default',
        name: '默认',
        endpoint: kBuiltInAgentEndpoint,
        model: kBuiltInAgentModel,
        apiKey: kBuiltInAgentApiKey,
        needsApiKey: kBuiltInAgentApiKey.isEmpty,
      );
    }
    final preset = kAgentPresets.first; // opencode-zen-free
    return AgentConfig(
      id: 'default',
      name: preset.label,
      endpoint: preset.endpoint,
      model: preset.model,
      needsApiKey: preset.needsApiKey,
      presetId: preset.id,
    );
  }

  /// 读取全部配置；无配置时初始化一个默认配置。
  Future<List<AgentConfig>> loadAll() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_kConfigs);
    if (raw == null || raw.isEmpty) {
      final def = _defaultConfig;
      await _saveAll(sp, [def]);
      return [def];
    }
    try {
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => AgentConfig.fromJson(e is Map ? Map<String, dynamic>.from(e) : {}))
          .where((c) => c.endpoint.isNotEmpty || c.model.isNotEmpty)
          .toList();
      if (list.isEmpty) {
        final def = _defaultConfig;
        await _saveAll(sp, [def]);
        return [def];
      }
      return list;
    } catch (_) {
      return [_defaultConfig];
    }
  }

  Future<void> _saveAll(SharedPreferences sp, List<AgentConfig> configs) async {
    await sp.setString(_kConfigs, jsonEncode(configs.map((c) => c.toJson()).toList()));
  }

  Future<void> saveAll(List<AgentConfig> configs) async {
    final sp = await SharedPreferences.getInstance();
    await _saveAll(sp, configs);
  }

  /// 当前启用的配置 id（不存在则取第一个）。
  Future<String> activeConfigId() async {
    final sp = await SharedPreferences.getInstance();
    final saved = sp.getString(_kActive);
    final all = await loadAll();
    if (saved != null && all.any((c) => c.id == saved)) return saved;
    if (all.isEmpty) return '';
    return all.first.id;
  }

  /// 设置当前启用配置。
  Future<void> setActiveConfig(String id) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kActive, id);
  }

  /// 读取当前启用配置。
  Future<AgentConfig> load() async {
    final all = await loadAll();
    final active = await activeConfigId();
    for (final c in all) {
      if (c.id == active) return c;
    }
    return all.isNotEmpty ? all.first : _defaultConfig;
  }

  /// 新增一份配置（生成唯一 id）。
  Future<AgentConfig> add(AgentConfig config) async {
    final all = await loadAll();
    final id = config.id.isNotEmpty
        ? config.id
        : 'cfg-${DateTime.now().millisecondsSinceEpoch}';
    final newConfig = config.copyWith(id: id);
    all.add(newConfig);
    await saveAll(all);
    await setActiveConfig(id);
    return newConfig;
  }

  /// 更新一份配置。
  Future<void> update(AgentConfig config) async {
    final all = await loadAll();
    final i = all.indexWhere((c) => c.id == config.id);
    if (i < 0) {
      await add(config);
      return;
    }
    all[i] = config;
    await saveAll(all);
  }

  /// 删除一份配置（至少保留一份；删除当前启用则切到第一个）。
  Future<void> remove(String id) async {
    final all = await loadAll();
    if (all.length <= 1) return;
    all.removeWhere((c) => c.id == id);
    await saveAll(all);
    final active = await activeConfigId();
    if (active == id && all.isNotEmpty) {
      await setActiveConfig(all.first.id);
    }
  }

  /// 由内置预设创建配置（或更新已有同 presetId 配置）。
  Future<AgentConfig> createFromPreset(AgentPreset preset,
      {String? apiKey, String? model}) async {
    final all = await loadAll();
    AgentConfig? existing;
    for (final c in all) {
      if (c.presetId == preset.id) {
        existing = c;
        break;
      }
    }
    if (existing != null) {
      final updated = existing.copyWith(
        apiKey: apiKey ?? existing.apiKey,
        model: model ?? existing.model,
      );
      await update(updated);
      return updated;
    }
    final created = await add(AgentConfig(
      name: preset.label,
      endpoint: preset.endpoint,
      model: model ?? preset.model,
      apiKey: apiKey ?? '',
      needsApiKey: preset.needsApiKey,
      presetId: preset.id,
    ));
    return created;
  }

  /// 恢复默认：清空配置列表，重建默认配置并启用。
  Future<AgentConfig> restoreDefault() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kConfigs);
    await sp.remove(_kActive);
    final def = _defaultConfig;
    await _saveAll(sp, [def]);
    return def;
  }
}
