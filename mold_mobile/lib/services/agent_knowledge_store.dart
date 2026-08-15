/// AI 知识库云端同步服务：知识条目以云端 agent_knowledge 表为真源，
/// PC/移动端共用同一份；本地 shared_preferences 仅作离线缓存兜底。
///
/// 表：agent_knowledge
///   entry      text primary key   —— 知识条目（一句话）
///   updated_at timestamptz
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import 'supabase_client.dart';
import 'supabase_config.dart';

class AgentKnowledgeStore {
  AgentKnowledgeStore._();
  static final AgentKnowledgeStore instance = AgentKnowledgeStore._();

  SupabaseClient? _client;
  SupabaseClient get _supabase => _client ??= builtInSupabaseClient();

  static const String _table = 'agent_knowledge';
  static const String _kCacheKey = 'agent_knowledge_cache_v1';

  /// 读取全部知识条目（云端真源；云端不可用时回退本地缓存）。
  Future<List<String>> load() async {
    try {
      await _supabase.ensureInitialized();
      final data = await Supabase.instance.client
          .from(_table)
          .select('entry')
          .order('updated_at', ascending: false);
      final entries = <String>[];
      for (final item in data) {
        final e = '${item['entry'] ?? ''}'.trim();
        if (e.isNotEmpty) entries.add(e);
      }
      await _saveCache(entries);
      return entries;
    } catch (_) {
      return _loadCache();
    }
  }

  /// 添加一条知识（去重，最多 100 条）。返回是否成功。
  Future<bool> add(String entry) async {
    entry = entry.trim();
    if (entry.isEmpty) return false;
    try {
      await _supabase.ensureInitialized();
      await Supabase.instance.client
          .from(_table)
          .upsert({'entry': entry, 'updated_at': DateTime.now().toIso8601String()});
      // 更新缓存（去重并保留最新在前）
      final cache = await _loadCache();
      cache.remove(entry);
      cache.insert(0, entry);
      if (cache.length > 100) {
        cache.removeRange(100, cache.length);
      }
      await _saveCache(cache);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 按原文删除一条知识。返回是否删除成功（精确匹配）。
  Future<bool> remove(String entry) async {
    entry = entry.trim();
    if (entry.isEmpty) return false;
    try {
      await _supabase.ensureInitialized();
      await Supabase.instance.client
          .from(_table)
          .delete()
          .eq('entry', entry);
      final cache = await _loadCache();
      final removed = cache.remove(entry);
      await _saveCache(cache);
      return removed;
    } catch (_) {
      return false;
    }
  }

  Future<void> _saveCache(List<String> entries) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kCacheKey, jsonEncode(entries));
  }

  Future<List<String>> _loadCache() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_kCacheKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => '${e ?? ''}').where((s) => s.isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }
}
