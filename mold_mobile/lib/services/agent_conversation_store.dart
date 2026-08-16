/// AI 助手会话云端同步服务：多会话架构（对齐 PC 端）。
///
/// 架构：
///   - 会话列表本地维护（shared_preferences，含 id/标题/更新时间），
///     PC/移动端各自维护自己的列表；
///   - 消息按 sessionId 存云端 agent_chat_messages 表，
///     同一 sessionId（如另一端创建的会话被载入后）两端可见；
///   - 云端发现：SELECT DISTINCT sessionId 拉取其他端创建的会话，
///     可在「会话列表」中合并展示。
///
/// 表：agent_chat_messages
///   id         text primary key
///   sessionId  text                —— 会话 ID
///   role       text                —— user | assistant
///   content    text
///   reasoning  text                —— 思考过程（assistant 可空）
///   createdAt  text                —— 客户端本地时间（ISO 8601），用于排序
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import 'agent_service.dart';
import 'supabase_client.dart';
import 'supabase_config.dart';

/// 一个 AI 会话的元数据（本地维护）。
class AgentSessionMeta {
  final String id;
  String title;
  int updatedAt;
  AgentSessionMeta({required this.id, required this.title, required this.updatedAt});

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'updatedAt': updatedAt};

  static AgentSessionMeta fromJson(Map<String, dynamic> json) => AgentSessionMeta(
        id: '${json['id'] ?? ''}',
        title: '${json['title'] ?? '新对话'}',
        updatedAt: (json['updatedAt'] is num)
            ? (json['updatedAt'] as num).toInt()
            : DateTime.now().millisecondsSinceEpoch,
      );
}

class AgentConversationStore {
  AgentConversationStore._();
  static final AgentConversationStore instance = AgentConversationStore._();

  SupabaseClient? _client;
  SupabaseClient get _supabase => _client ??= builtInSupabaseClient();

  static const String _table = 'agent_chat_messages';
  static const String _kSessionsKey = 'agent_sessions_v1';
  static const String _kLastUsedKey = 'agent_last_session_id_v1';

  /// 记住上次使用的会话 id（下次进入恢复，而非自动切到最新）。
  Future<String?> lastUsedSessionId() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getString(_kLastUsedKey);
  }

  /// 保存上次使用的会话 id。
  Future<void> saveLastUsedSessionId(String? sessionId) async {
    final sp = await SharedPreferences.getInstance();
    if (sessionId == null || sessionId.isEmpty) {
      await sp.remove(_kLastUsedKey);
    } else {
      await sp.setString(_kLastUsedKey, sessionId);
    }
  }

  // ==================== 会话列表（本地） ====================

  /// 读取本地会话列表（按 updatedAt 倒序）。
  Future<List<AgentSessionMeta>> loadSessions() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_kSessionsKey);
    if (raw == null || raw.isEmpty) {
      // 无本地列表：默认创建一个空会话
      final def = [AgentSessionMeta(id: 'session-default', title: '新对话', updatedAt: DateTime.now().millisecondsSinceEpoch)];
      await _saveSessions(sp, def);
      return def;
    }
    try {
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => AgentSessionMeta.fromJson(e is Map ? Map<String, dynamic>.from(e) : {}))
          .toList();
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list;
    } catch (_) {
      return [AgentSessionMeta(id: 'session-default', title: '新对话', updatedAt: DateTime.now().millisecondsSinceEpoch)];
    }
  }

  Future<void> _saveSessions(SharedPreferences sp, List<AgentSessionMeta> sessions) async {
    await sp.setString(
        _kSessionsKey, jsonEncode(sessions.map((s) => s.toJson()).toList()));
  }

  /// 保存会话列表（供 UI 改动后回写）。
  Future<void> saveSessions(List<AgentSessionMeta> sessions) async {
    final sp = await SharedPreferences.getInstance();
    sessions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    await _saveSessions(sp, sessions);
  }

  /// 更新单个会话的标题/时间。
  Future<void> updateSession({required String id, String? title, int? updatedAt}) async {
    final sessions = await loadSessions();
    var changed = false;
    for (final s in sessions) {
      if (s.id == id) {
        if (title != null) {
          s.title = title;
          changed = true;
        }
        if (updatedAt != null) {
          s.updatedAt = updatedAt;
          changed = true;
        }
      }
    }
    if (changed) await saveSessions(sessions);
  }

  /// 新增会话到本地列表。
  Future<void> addSession(AgentSessionMeta meta) async {
    final sessions = await loadSessions();
    if (sessions.any((s) => s.id == meta.id)) return;
    sessions.add(meta);
    await saveSessions(sessions);
  }

  /// 删除会话（本地列表；云端消息一并删除）。
  Future<void> deleteSession(String id) async {
    final sessions = await loadSessions();
    sessions.removeWhere((s) => s.id == id);
    await saveSessions(sessions);
    await _deleteCloudMessages(id);
  }

  /// 从云端发现其他端创建的会话（DISTINCT sessionId），合并进本地列表。
  /// 返回新发现的会话数。
  Future<int> discoverCloudSessions() async {
    final local = await loadSessions();
    final localIds = local.map((s) => s.id).toSet();
    var added = 0;
    try {
      await _supabase.ensureInitialized();
      final data = await Supabase.instance.client
          .from(_table)
          .select('sessionId')
          .limit(5000)
          .timeout(const Duration(seconds: 8));
      final cloudIds = <String>{};
      for (final item in data) {
        final sid = '${item['sessionId'] ?? ''}';
        if (sid.isNotEmpty) cloudIds.add(sid);
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final sid in cloudIds) {
        if (!localIds.contains(sid) && !sid.startsWith('session-')) {
          // 其他端创建的会话（非本机 session- 前缀）——本机也以 session- 前缀统一？不：
          // 保留原始 id 才能让两端共用同一会话，故直接使用云端 sessionId。
          if (!sid.startsWith('session-')) {
            local.add(AgentSessionMeta(id: sid, title: '云端会话', updatedAt: now));
            added++;
          }
        }
      }
      if (added > 0) await saveSessions(local);
    } catch (_) {}
    return added;
  }

  // ==================== 消息（云端，按 sessionId） ====================

  /// 拉取指定会话的全部消息（旧→新）。
  /// 排序按 id（CH 序号）：id 由云端 next_id 递增分配，反映真实插入顺序。
  /// 不能用 createdAt 排序——编辑重发会重建全部消息并重写 createdAt，
  /// 且 next_id 取号与取当前时间存在竞态，createdAt 可能与真实顺序相反，
  /// 导致顺序错乱、同一角色连续出现（如 CH0038 的 createdAt 早于 CH0037）。
  Future<List<AgentMessage>> loadMessages(String sessionId) async {
    try {
      await _supabase.ensureInitialized();
      final data = await Supabase.instance.client
          .from(_table)
          .select()
          .eq('sessionId', sessionId)
          .order('id', ascending: true);
      final messages = <AgentMessage>[];
      for (final item in data) {
        final role = '${item['role'] ?? ''}';
        final content = '${item['content'] ?? ''}';
        if (role.isEmpty || content.isEmpty) continue;
        messages.add(AgentMessage(
          role: role,
          content: content,
          reasoning: item['reasoning'] == null
              ? null
              : '${item['reasoning']}'.isNotEmpty
                  ? '${item['reasoning']}'
                  : null,
        ));
      }
      return messages;
    } catch (_) {
      // 云端不可用时返回空（本地会话继续可用，但不会持久化）。
      return const [];
    }
  }

  /// 追加一条消息到云端（按 sessionId）。返回是否成功。
  Future<bool> append(String sessionId, AgentMessage message) async {
    try {
      await _supabase.ensureInitialized();
      final id = await _nextId();
      final row = <String, String>{
        'id': id,
        'sessionId': sessionId,
        'role': message.role,
        'content': message.content,
        'createdAt': DateTime.now().toIso8601String(),
      };
      if (message.reasoning != null && message.reasoning!.isNotEmpty) {
        row['reasoning'] = message.reasoning!;
      }
      await Supabase.instance.client.from(_table).upsert(row);
      return true;
    } catch (e) {
      // 同步失败：不再静默吞掉，返回 false 供调用方感知（如重建会话）。
      // ignore: avoid_print
      print('[AgentChat] append 失败: $e');
      return false;
    }
  }

  /// 清空指定会话的云端消息。返回是否成功。
  Future<bool> clearMessages(String sessionId) async {
    try {
      await _supabase.ensureInitialized();
      await Supabase.instance.client
          .from(_table)
          .delete()
          .eq('sessionId', sessionId);
      return true;
    } catch (e) {
      // ignore: avoid_print
      print('[AgentChat] clearMessages 失败: $e');
      return false;
    }
  }

  /// 重建会话的云端消息（清空后按序重新写入，用于编辑重发后云端与本地一致）。
  /// 任一步失败立即返回 false（云端可能残留旧消息，调用方需提示用户）。
  Future<bool> rebuildSession(
      String sessionId, List<AgentMessage> messages) async {
    final cleared = await clearMessages(sessionId);
    if (!cleared) {
      // 清空失败：旧消息可能残留，不能再重建，否则新旧并存。
      return false;
    }
    for (final m in messages) {
      final ok = await append(sessionId, m);
      if (!ok) return false;
    }
    return true;
  }

  /// 删除指定会话的云端消息（配合删除会话）。
  Future<void> _deleteCloudMessages(String sessionId) => clearMessages(sessionId);

  /// 本地序号：云端 next_id 失败时保证回退 id 唯一（避免同毫秒多条 id 冲突覆盖）。
  int _localSeq = 0;

  Future<String> _nextId() async {
    final cloud = await _supabase.nextId('agent_chat', 'CH');
    if (cloud != null && cloud.isNotEmpty) return cloud;
    _localSeq++;
    return 'CH${DateTime.now().millisecondsSinceEpoch}-$_localSeq';
  }
}
