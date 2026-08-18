/// AI 知识库管理页（云端 agent_knowledge 表，PC/移动端共用）。
/// 查看/添加/删除知识条目；数据云端为真源，AI 回答时会参考。
library;

import 'package:flutter/material.dart';

import '../services/agent_knowledge_store.dart';
import '../services/connectivity_service.dart';
import 'theme.dart';

class AgentKnowledgePage extends StatefulWidget {
  const AgentKnowledgePage({super.key});

  @override
  State<AgentKnowledgePage> createState() => _AgentKnowledgePageState();
}

class _AgentKnowledgePageState extends State<AgentKnowledgePage> {
  final _input = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  List<String> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final items = await AgentKnowledgeStore.instance.load();
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  void _offlineTip(BuildContext context) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('当前离线，仅可浏览')));
  }

  Future<void> _add() async {
    final text = _input.text.trim();
    if (text.isEmpty || _saving) return;
    setState(() => _saving = true);
    final ok = await AgentKnowledgeStore.instance.add(text);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? '已添加到知识库，之后回答都会参考' : '添加失败（云端不可用）'),
      backgroundColor: kSurface,
    ));
    if (ok) {
      _input.clear();
      await _load();
    }
  }

  Future<void> _remove(String entry) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('删除知识条目'),
        content: Text('删除这条知识？删除后 AI 将不再参考它。\n\n"$entry"'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: kTextDim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('删除', style: TextStyle(color: kWarn)),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    final ok = await AgentKnowledgeStore.instance.remove(entry);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? '已删除' : '删除失败（云端不可用）'),
      backgroundColor: kSurface,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(title: const Text('AI 知识库')),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? Center(
                    child: CircularProgressIndicator(color: kPrimary))
                : _items.isEmpty
                    ? Center(
                        child: Text('暂无内容，下方添加知识条目。',
                            style: TextStyle(color: kTextDim)),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(12),
                        itemCount: _items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          final entry = _items[i];
                          return Container(
                            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                            decoration: BoxDecoration(
                              color: kSurface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: kBorder),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 22,
                                  height: 22,
                                  decoration: BoxDecoration(
                                    color: kPrimary,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Center(
                                    child: Text('${i + 1}',
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600)),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(entry,
                                      style: TextStyle(
                                          color: kText,
                                          fontSize: 13.5,
                                          height: 1.6)),
                                ),
                                IconButton(
                                  icon: Icon(Icons.delete_outline,
                                      color: kTextDim, size: 20),
                                  onPressed: () => _remove(entry),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            decoration: BoxDecoration(
              color: kSurface,
              border: Border(top: BorderSide(color: kBorder)),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      style: TextStyle(color: kText, fontSize: 14),
                      minLines: 1,
                      maxLines: 3,
                      decoration: InputDecoration(
                        hintText: '输入要保存的知识，例如：ST2.0 最接近 ST1.9 与 ST2.2',
                        hintStyle: TextStyle(color: kTextDim),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        filled: true,
                        fillColor: kBg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ValueListenableBuilder<bool>(
                    valueListenable: ConnectivityService.instance.onlineNotifier,
                    builder: (context, online, _) => FilledButton(
                      onPressed: _saving || !online
                          ? (online ? null : () => _offlineTip(context))
                          : _add,
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            online ? kPrimary : kTextDim.withValues(alpha: 0.4),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                      child: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : Text(online ? '添加' : '离线',
                              style: const TextStyle(fontSize: 14)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
