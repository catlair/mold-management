/// AI 助手服务：调用 OpenAI 兼容接口（流式），并将本地业务数据
/// 打包为上下文注入系统提示词，让助手基于真实数据回答（对齐 PC 端 agent.rs）。
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/constants.dart';
import '../data/db_service.dart';
import 'agent_config.dart';

/// 单条对话消息。
class AgentMessage {
  final String role; // user | assistant
  final String content;
  final String? reasoning;
  const AgentMessage({
    required this.role,
    required this.content,
    this.reasoning,
  });

  Map<String, String> toJson() => {'role': role, 'content': content};
}

/// 流式回调：收到一段增量（正文或 reasoning）。
typedef AgentStreamCallback = void Function({
  required String text,
  required bool isReasoning,
});

class AgentService {
  AgentService._();
  static final AgentService instance = AgentService._();

  /// 业务领域规则提示词（移植 PC 端 BUSINESS_RULES_PROMPT 精简版）。
  static const String _businessRulesPrompt = '''
【螺丝规格业务规则（务必遵循）】
1. 头型与牙型是两个独立维度，不要混淆：
   - 头型（头部形状）：P形=锅头/平圆头/半圆头、B形=圆扁头、V形=毛菇头、R形=盘头、T形=大扁头、F形=平头、I形=圆柱头、O形=半沉头、外六角。
   - 牙型（螺纹类型）：机牙（公制粗牙）、自攻牙/自攻、B牙等。
2. 螺丝名称中的尺寸含义：如 4.2 X 13 表示大径 4.2mm、长度 13mm；M 表示公制。
3. 公差符号：± 对称公差、~ 范围、/ 非对称公差（如 8+0.05/-0.02）。
4. 不编造数据：只能根据提供的业务数据回答，未列出的记录不代表不存在。
''';

  /// 基础助手提示词（移植 PC 端 DEFAULT_SYSTEM_PROMPT 精简版）。
  static const String _basePrompt = '''
你是模具管理系统内置助手。你只能根据提供的业务数据回答，不要编造不存在的记录。
上下文中的 data 只包含每张表的部分记录，totals 给出每张表的真实记录总数。
查询库存时优先参考「库存汇总」数据（实时全量）。
当用户查询的记录未出现在已加载数据中时：对照 totals 判断该表是否还有更多记录，
若有则明确告知「该表共 N 条记录，已加载的部分中未找到」，引导用户用更精确关键词重新查询；
不要武断回答「不存在」。
回答尽量简洁，使用 Markdown 表格展示数据；涉及数据变更时，仅告知用户可在对应页面操作，不要直接修改。
''';

  /// 从本地 SQLite 收集数据上下文 JSON 字符串。
  Future<String> _buildDataContext({int limitPerTable = 30}) async {
    final db = DbService.instance;
    if (!db.hasDatabase) {
      return '{"totals":{},"data":{},"note":"本地数据库尚未同步"}';
    }
    final infoTables = <String, TableDef>{
      '螺丝规格': Tables.screwSpec,
      '冲头': Tables.punchInfo,
      '牙板': Tables.dieInfo,
      '皮带': Tables.beltInfo,
      '主模具': Tables.mainMoldInfo,
      '剪刀': Tables.scissorInfo,
      '上冲': Tables.upperPunchInfo,
    };
    final stockTables = <String, TableDef>{
      '冲头库存汇总': Tables.punchStock,
      '牙板库存汇总': Tables.dieStock,
      '皮带库存汇总': Tables.beltStock,
      '主模具库存汇总': Tables.mainMoldStock,
      '剪刀库存汇总': Tables.scissorStock,
      '上冲库存汇总': Tables.upperPunchStock,
    };

    Future<List<Map<String, Object?>>> takeAll(TableDef t) async {
      try {
        final rows = await db.rowsOf(t);
        return rows.take(limitPerTable).toList();
      } catch (_) {
        return [];
      }
    }

    final totals = <String, int>{};
    final data = <String, List<Map<String, Object?>>>{};

    for (final entry in infoTables.entries) {
      final rows = await takeAll(entry.value);
      totals[entry.key] = rows.length;
      data[entry.key] = rows;
    }
    for (final entry in stockTables.entries) {
      final rows = await takeAll(entry.value);
      totals[entry.key] = rows.length;
      data[entry.key] = rows;
    }

    return jsonEncode({
      'totals': totals,
      'data': data,
    });
  }

  /// 构建系统提示词（业务规则 + 基础 + 数据上下文）。
  Future<String> buildSystemPrompt() async {
    final ctx = await _buildDataContext();
    return '$_businessRulesPrompt\n\n$_basePrompt\n\n当前系统数据上下文：\n$ctx';
  }

  /// 调用 OpenAI 兼容接口（流式）。
  /// [messages] 不含 system（自动注入）；[onStream] 收到增量回调（可空）。
  /// 返回 (完整回答, 思考过程?)。
  Future<(String, String?)> chat({
    required AgentConfig config,
    required List<AgentMessage> history,
    required String question,
    AgentStreamCallback? onStream,
  }) async {
    if (!config.isConfigured) {
      throw StateError('AI 服务未配置：请先在助手设置中选择服务或填写接口地址与模型');
    }
    if (config.keyRequired) {
      throw StateError('该服务需要 API Key，请先在「AI 助手」设置中填写');
    }
    final system = await buildSystemPrompt();
    final messages = <Map<String, String>>[
      {'role': 'system', 'content': system},
      ...history.map((m) => m.toJson()),
      {'role': 'user', 'content': question},
    ];

    final endpoint = config.endpoint.trim().replaceAll(RegExp(r'/+$'), '');
    final url = endpoint.endsWith('/chat/completions')
        ? endpoint
        : '$endpoint/chat/completions';

    final body = jsonEncode({
      'model': config.model.trim(),
      'messages': messages,
      'temperature': 0.1,
      'max_tokens': 4096,
      'stream': true,
    });

    final request = http.Request('POST', Uri.parse(url))
      ..headers['Content-Type'] = 'application/json'
      ..headers['Accept'] = 'text/event-stream';
    if (config.apiKey.trim().isNotEmpty) {
      request.headers['Authorization'] = 'Bearer ${config.apiKey.trim()}';
    }
    request.body = body;

    final client = http.Client();
    try {
      final response = await client.send(request);
      if (response.statusCode != 200) {
        final errText = await response.stream.bytesToString();
        throw StateError('AI 接口返回 HTTP ${response.statusCode}：$errText');
      }
      // 逐行解析 SSE
      final fullText = StringBuffer();
      final fullReasoning = StringBuffer();
      final stream = response.stream.transform(utf8.decoder);
      final lines = stream.transform(const LineSplitter());
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload == '[DONE]') break;
        if (payload.isEmpty) continue;
        try {
          final json = jsonDecode(payload) as Map<String, dynamic>;
          final choices = json['choices'] as List?;
          if (choices == null || choices.isEmpty) continue;
          final delta = choices.first['delta'] as Map<String, dynamic>? ?? {};
          final content = delta['content'] as String?;
          final reasoning = delta['reasoning_content'] as String?;
          if (content != null && content.isNotEmpty) {
            fullText.write(content);
            onStream?.call(text: content, isReasoning: false);
          }
          if (reasoning != null && reasoning.isNotEmpty) {
            fullReasoning.write(reasoning);
            onStream?.call(text: reasoning, isReasoning: true);
          }
        } catch (_) {
          // 忽略无法解析的 SSE 行
        }
      }
      final text = fullText.toString();
      if (text.trim().isEmpty) {
        throw StateError('AI 接口返回空内容');
      }
      final reasoning = fullReasoning.toString();
      return (text, reasoning.isEmpty ? null : reasoning);
    } finally {
      client.close();
    }
  }
}
