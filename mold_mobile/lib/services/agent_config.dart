/// AI 助手配置：多份配置（对齐 PC 端 builtin_agent_providers + 自定义）。
///
/// 结构：一份份 AgentConfig 保存为配置列表，当前使用其中一份。
/// 内置预设（kAgentPresets）作为「快捷模板」可直接创建配置；
/// 自定义接口可自由填写。默认创建 OpenCode Zen 免费版配置（无需 Key）。
///
/// 优先级：App 内配置列表（shared_preferences） > 构建注入（--dart-define） > 内置默认。
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'error_log.dart';

/// OpenCode Zen 网关地址（免费版/需 Key 版共用，对齐 PC 端 OPENCODE_ZEN_BASE）。
const String kOpenCodeZenBase = 'https://opencode.ai/zen/v1';

/// Cloudflare Workers LLM 代理网关地址（隐藏 API Key + 解决浏览器 CORS）。
/// 当配置 endpoint 指向此代理时，请求走 CF 代理，apiKey 由 Worker 持有，
/// 通过 X-Provider 头选择上游服务商。
const String kCfLlmProxyBase = 'https://mold-llm-proxy.thefish.icu/v1';

/// 内置服务商预设（对齐 PC 端 builtin_agent_providers）。
class AgentPreset {
  final String id;
  final String label;
  final String endpoint;
  final String model;
  final bool needsApiKey;
  /// CF 代理上游服务商（非空表示走 CF Workers 代理，key 仍由用户填并透传）。
  final String? provider;
  const AgentPreset({
    required this.id,
    required this.label,
    required this.endpoint,
    required this.model,
    required this.needsApiKey,
    this.provider,
  });

  /// 转为可编辑的 AgentConfig（从预设创建配置时用）。
  AgentConfig toConfig() => AgentConfig(
        id: id,
        name: label,
        endpoint: endpoint,
        model: model,
        needsApiKey: needsApiKey,
        presetId: id,
        provider: provider,
      );
}

/// OpenCode Zen 模型预设（对齐 PC 端 src/config/zenModels.ts，2026-08-07）。
class ZenModel {
  final String id;
  final String label;
  final bool free;
  const ZenModel(this.id, this.label, {this.free = false});
}

/// 全部 OpenCode Zen 模型（需 Key 版可选全部；免费版只取 free=true）。
const List<ZenModel> kZenModelPresets = [
  // responses
  ZenModel('gpt-5.6-sol', 'GPT 5.6 Sol'),
  ZenModel('gpt-5.6-terra', 'GPT 5.6 Terra'),
  ZenModel('gpt-5.6-luna', 'GPT 5.6 Luna'),
  ZenModel('gpt-5.5', 'GPT 5.5'),
  ZenModel('gpt-5.5-pro', 'GPT 5.5 Pro'),
  ZenModel('gpt-5.4', 'GPT 5.4'),
  ZenModel('gpt-5.4-pro', 'GPT 5.4 Pro'),
  ZenModel('gpt-5.4-mini', 'GPT 5.4 Mini'),
  ZenModel('gpt-5.4-nano', 'GPT 5.4 Nano'),
  ZenModel('gpt-5.3-codex', 'GPT 5.3 Codex'),
  ZenModel('gpt-5.3-codex-spark', 'GPT 5.3 Codex Spark'),
  ZenModel('gpt-5.2', 'GPT 5.2'),
  ZenModel('gpt-5.2-codex', 'GPT 5.2 Codex'),
  ZenModel('gpt-5.1', 'GPT 5.1'),
  ZenModel('gpt-5.1-codex', 'GPT 5.1 Codex'),
  ZenModel('gpt-5.1-codex-max', 'GPT 5.1 Codex Max'),
  ZenModel('gpt-5.1-codex-mini', 'GPT 5.1 Codex Mini'),
  ZenModel('gpt-5', 'GPT 5'),
  ZenModel('gpt-5-codex', 'GPT 5 Codex'),
  ZenModel('gpt-5-nano', 'GPT 5 Nano'),
  ZenModel('grok-4.5', 'Grok 4.5'),
  ZenModel('grok-build-0.1', 'Grok Build 0.1'),
  // anthropic
  ZenModel('claude-fable-5', 'Claude Fable 5'),
  ZenModel('claude-opus-5', 'Claude Opus 5'),
  ZenModel('claude-opus-4-8', 'Claude Opus 4.8'),
  ZenModel('claude-opus-4-7', 'Claude Opus 4.7'),
  ZenModel('claude-opus-4-6', 'Claude Opus 4.6'),
  ZenModel('claude-opus-4-5', 'Claude Opus 4.5'),
  ZenModel('claude-sonnet-5', 'Claude Sonnet 5'),
  ZenModel('claude-sonnet-4-6', 'Claude Sonnet 4.6'),
  ZenModel('claude-sonnet-4-5', 'Claude Sonnet 4.5'),
  ZenModel('claude-haiku-4-5', 'Claude Haiku 4.5'),
  ZenModel('qwen3.7-max', 'Qwen3.7 Max'),
  ZenModel('qwen3.7-plus', 'Qwen3.7 Plus'),
  ZenModel('qwen3.6-plus', 'Qwen3.6 Plus'),
  ZenModel('qwen3.5-plus', 'Qwen3.5 Plus'),
  // gemini
  ZenModel('gemini-3.6-flash', 'Gemini 3.6 Flash'),
  ZenModel('gemini-3.5-flash', 'Gemini 3.5 Flash'),
  ZenModel('gemini-3.5-flash-lite', 'Gemini 3.5 Flash Lite'),
  ZenModel('gemini-3.1-pro', 'Gemini 3.1 Pro'),
  ZenModel('gemini-3-flash', 'Gemini 3 Flash'),
  // openai 系列（含免费模型）
  ZenModel('deepseek-v4-pro', 'DeepSeek V4 Pro'),
  ZenModel('deepseek-v4-flash', 'DeepSeek V4 Flash'),
  ZenModel('minimax-m3', 'MiniMax M3'),
  ZenModel('minimax-m2.7', 'MiniMax M2.7'),
  ZenModel('minimax-m2.5', 'MiniMax M2.5'),
  ZenModel('glm-5.2', 'GLM 5.2'),
  ZenModel('glm-5.1', 'GLM 5.1'),
  ZenModel('glm-5', 'GLM 5'),
  ZenModel('kimi-k2.5', 'Kimi K2.5'),
  ZenModel('kimi-k2.6', 'Kimi K2.6'),
  ZenModel('kimi-k2.7-code', 'Kimi K2.7 Code'),
  ZenModel('kimi-k3', 'Kimi K3'),
  ZenModel('big-pickle', 'Big Pickle', free: true),
  ZenModel('mimo-v2.5-free', 'MiMo-V2.5 Free', free: true),
  ZenModel('laguna-s-2.1-free', 'Laguna S 2.1 Free', free: true),
  ZenModel('ling-3.0-tiny-free', 'Ling-3.0-tiny Free', free: true),
  ZenModel('longcat-2.0-free', 'LongCat-2.0 Free', free: true),
  ZenModel('north-mini-code-free', 'North Mini Code Free', free: true),
  ZenModel('nemotron-3-ultra-free', 'Nemotron 3 Ultra Free', free: true),
  ZenModel('deepseek-v4-flash-free', 'DeepSeek V4 Flash Free', free: true),
];

/// OpenCode Zen 免费模型列表（免费版服务商只能选这些）。
/// 注意：不能是 const（where 过滤在运行期计算）。
final List<ZenModel> kZenFreeModelPresets =
    List.unmodifiable(kZenModelPresets.where((m) => m.free));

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
  // CF Workers 代理：解决浏览器跨域（CORS）。key 仍由用户填，经代理透传上游，代理不持有 key。
  AgentPreset(
    id: 'cf-deepseek',
    label: 'DeepSeek（CF 代理）',
    endpoint: '$kCfLlmProxyBase/chat/completions',
    model: 'deepseek-chat',
    needsApiKey: true,
    provider: 'deepseek',
  ),
  AgentPreset(
    id: 'cf-opencode',
    label: 'OpenCode Zen（CF 代理）',
    endpoint: '$kCfLlmProxyBase/chat/completions',
    model: 'deepseek-v4-flash',
    needsApiKey: true,
    provider: 'opencode',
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
  /// CF 代理的上游服务商（如 'opencode'/'deepseek'）。非空时表示走 CF Workers 代理，
  /// apiKey 由 Worker 持有，请求带 X-Provider 头。
  final String? provider;
  const AgentConfig({
    this.id = '',
    this.name = '',
    this.endpoint = '',
    this.model = '',
    this.apiKey = '',
    this.needsApiKey = true,
    this.presetId,
    this.provider,
  });

  bool get isConfigured => endpoint.isNotEmpty && model.isNotEmpty;
  bool get keyRequired => needsApiKey && apiKey.trim().isEmpty;
  /// 是否走 CF 代理（endpoint 指向 CF 代理且指定了 provider）。
  bool get viaCfProxy => provider != null && provider!.trim().isNotEmpty;
  /// CF 代理选用的上游服务商（无则默认 opencode）。
  String get cfProvider => (provider ?? 'opencode').trim();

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
        'provider': provider,
      };

  static AgentConfig fromJson(Map<String, dynamic> json) => AgentConfig(
        id: '${json['id'] ?? ''}',
        name: '${json['name'] ?? ''}',
        endpoint: '${json['endpoint'] ?? ''}',
        model: '${json['model'] ?? ''}',
        apiKey: '${json['apiKey'] ?? ''}',
        needsApiKey: json['needsApiKey'] == true,
        presetId: json['presetId'] as String?,
        provider: json['provider'] as String?,
      );

  AgentConfig copyWith({
    String? id,
    String? name,
    String? endpoint,
    String? model,
    String? apiKey,
    bool? needsApiKey,
    String? presetId,
    String? provider,
  }) =>
      AgentConfig(
        id: id ?? this.id,
        name: name ?? this.name,
        endpoint: endpoint ?? this.endpoint,
        model: model ?? this.model,
        apiKey: apiKey ?? this.apiKey,
        needsApiKey: needsApiKey ?? this.needsApiKey,
        presetId: presetId ?? this.presetId,
        provider: provider ?? this.provider,
      );
}

class AgentConfigStore {
  AgentConfigStore._();
  static final AgentConfigStore instance = AgentConfigStore._();

  static const _kConfigs = 'agent.configs.v1';
  static const _kActive = 'agent.activeConfigId';

  /// 敏感凭据（AI apiKey）使用平台安全存储，不随配置 JSON 明文落盘（P0-4 加固）。
  static const FlutterSecureStorage _secure = FlutterSecureStorage();
  static String _apiKeySecureKey(String id) => 'agent.apikey.$id';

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
    List<AgentConfig> list;
    try {
      // 只有 JSON 解析失败（数据损坏）才回退默认配置；安全存储的读写错误
      // 在下方单独兜底，避免瞬时故障把用户已配置的端点整体重置、随后一次
      // 保存用默认值覆盖真实配置。
      list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => AgentConfig.fromJson(e is Map ? Map<String, dynamic>.from(e) : {}))
          .where((c) => c.endpoint.isNotEmpty || c.model.isNotEmpty)
          .toList();
    } catch (e) {
      await ErrorLog.instance.write('agent-config-load', e);
      return [_defaultConfig];
    }
    // 迁移 + 回填：旧版 JSON 内明文 apiKey 迁入安全存储并清除明文（P0-4 升级兼容）；
    // 再从安全存储回填各配置的真实 apiKey 到内存列表。
    var migrated = false;
    final sanitized = <AgentConfig>[]; // 落盘副本：apiKey 清空，与内存列表分离
    for (var i = 0; i < list.length; i++) {
      var c = list[i];
      if (c.apiKey.isNotEmpty) {
        try {
          await _secure.write(key: _apiKeySecureKey(c.id), value: c.apiKey);
          c = c.copyWith(apiKey: '');
          migrated = true;
        } catch (e) {
          // 写安全存储失败：保留原样（含明文）待下次启动重试迁移，
          // 避免抹掉唯一的 Key；不因此重置整份配置。
          await ErrorLog.instance.write('agent-config-migrate', e);
          sanitized.add(c);
          continue;
        }
      }
      sanitized.add(c);
      try {
        final key = await _secure.read(key: _apiKeySecureKey(c.id));
        if (key != null && key.isNotEmpty) {
          list[i] = c.copyWith(apiKey: key);
        }
      } catch (e) {
        // 读安全存储失败：该配置本次视为未填 Key（由 UI 提示），
        // 端点/模型等其余配置照常生效，不重置整个配置列表。
        await ErrorLog.instance.write('agent-config-load', e);
      }
    }
    if (migrated) {
      // 持久化「脱敏」副本而非内存列表，确保明文不会回写 shared_preferences。
      try {
        await sp.setString(
            _kConfigs, jsonEncode(sanitized.map((c) => c.toJson()).toList()));
      } catch (e) {
        // 落盘失败不影响本次使用；下次启动会再次尝试迁移（写安全存储幂等）。
        await ErrorLog.instance.write('agent-config-migrate', e);
      }
    }
    if (list.isEmpty) {
      final def = _defaultConfig;
      await _saveAll(sp, [def]);
      return [def];
    }
    return list;
  }

  Future<void> _saveAll(SharedPreferences sp, List<AgentConfig> configs) async {
    // 先写安全存储、再落盘脱敏 JSON：任一安全存储写入/删除失败时抛出明确异常，
    // 此时 shared_preferences 尚未改动——旧配置（不含明文的 JSON）仍在，
    // 既不会丢失端点配置，也不会留下「半更新」的中间态。
    try {
      for (final c in configs) {
        if (c.apiKey.isNotEmpty) {
          await _secure.write(key: _apiKeySecureKey(c.id), value: c.apiKey);
        } else {
          await _secure.delete(key: _apiKeySecureKey(c.id));
        }
      }
    } catch (e) {
      await ErrorLog.instance.write('agent-config-save', e);
      throw StateError('保存 AI 配置失败：安全存储不可用（$e）');
    }
    // 配置 JSON 内 apiKey 留空，回源时从安全存储回填。
    final sanitized = configs.map((c) => c.copyWith(apiKey: '')).toList();
    await sp.setString(_kConfigs, jsonEncode(sanitized.map((c) => c.toJson()).toList()));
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
    await _secure.delete(key: _apiKeySecureKey(id));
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
