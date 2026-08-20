/// AI 助手页：移动化聊天界面（参考主流移动端 AI 工具）。
/// 支持多会话（本地会话列表 + 云端按 sessionId 同步）、流式回复、
/// 思考过程折叠、Markdown 表格渲染、建议问题。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:image_picker/image_picker.dart';

import '../services/agent_change_executor.dart';
import '../services/agent_config.dart';
import '../services/agent_conversation_store.dart';
import '../services/agent_service.dart';
import '../services/app_log.dart';
import 'agent_knowledge_page.dart';
import 'agent_settings_page.dart';
import 'theme.dart';

class AgentPage extends StatefulWidget {
  const AgentPage({super.key});

  @override
  State<AgentPage> createState() => _AgentPageState();
}

class _AgentPageState extends State<AgentPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _sending = false;

  /// 当前会话的所有消息。
  final _messages = <AgentMessage>[];

  /// 会话列表（本地维护）。
  List<AgentSessionMeta> _sessions = [];

  /// 当前会话 id。
  String _currentSessionId = 'session-default';

  /// 当前会话标题。
  String _currentTitle = '新对话';

  /// 会话生成令牌：新建/切换/清空会话时自增，用于作废旧会话的流式任务，
  /// 避免旧 `_doChat` 的 onStream/完成回调继续 setState 污染新会话
  /// （否则会导致单会话内回复乱序、新建会话时 UI 卡死/黑屏）。
  int _generation = 0;

  /// 用户是否已主动切换/新建过会话（_init 完成后不得覆盖用户选择）。
  bool _userPickedSession = false;

  /// 会话弹层处理中标志（防重入：防止连点新建导致多个 sheet/异步并发）。
  bool _switchingSession = false;

  /// 当前流式输出的增量状态。
  String _streamText = '';
  String _streamReasoning = '';
  bool _streaming = false;

  /// 待用户确认的高风险变更（删除/导入等），确认后执行。
  List<AgentChange> _pendingChanges = [];

  /// 待确认变更执行中标志。
  bool _pendingApplying = false;

  /// 会话是否已初始化完成（加载中显示进度）。
  bool _loaded = false;

  /// 当前启用配置（用于聊天）。
  AgentConfig? _activeConfig;

  /// 待发送的本地图片（发送后清空）。用 XFile：io/Web 双端均可 readAsBytes。
  final List<XFile> _pickedImages = [];

  /// 选择本地图片（相册/文件）。
  Future<void> _pickImage() async {
    final picker = ImagePicker();
    try {
      final xfile = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (xfile == null || !mounted) return;
      setState(() {
        if (!_pickedImages.any((f) => f.path == xfile.path)) {
          _pickedImages.add(xfile);
        }
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('选择图片失败：$e'),
        backgroundColor: kSurface,
      ));
    }
  }

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    // 会话列表
    var sessions = await AgentConversationStore.instance.loadSessions();
    // 云端发现其他端创建的会话（内部有超时，失败不影响）
    await AgentConversationStore.instance.discoverCloudSessions();
    sessions = await AgentConversationStore.instance.loadSessions();
    // 记住上次使用的会话：优先恢复到上次会话，而非自动切到最新。
    final lastUsed = await AgentConversationStore.instance.lastUsedSessionId();
    final lastValid = sessions.any((s) => s.id == lastUsed);
    if (!mounted) return;
    setState(() {
      _sessions = sessions;
      if (!_userPickedSession) {
        if (lastValid) {
          // 恢复上次会话
          _currentSessionId = lastUsed!;
          _currentTitle = sessions
                  .where((s) => s.id == lastUsed)
                  .map((s) => s.title)
                  .firstOrNull ??
              '新对话';
        } else if (_currentSessionId == 'session-default' ||
            !sessions.any((s) => s.id == _currentSessionId)) {
          // 无上次会话或当前会话已被删除时，才选最新会话
          _currentSessionId =
              sessions.isNotEmpty ? sessions.first.id : 'session-default';
          _currentTitle = sessions.isNotEmpty ? sessions.first.title : '新对话';
        }
      }
    });
    // 当前会话消息（若初始化期间已新建/切换会话，则加载其消息）
    await _loadCurrentMessages();
    // 配置
    final config = await AgentConfigStore.instance.load();
    if (!mounted) return;
    setState(() => _activeConfig = config);
  }

  Future<void> _loadCurrentMessages() async {
    final stored =
        await AgentConversationStore.instance.loadMessages(_currentSessionId);
    if (!mounted) return;
    setState(() {
      _messages
        ..clear()
        ..addAll(stored);
      _loaded = true;
    });
    if (stored.isNotEmpty) _scrollToBottom();
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  static const _suggestions = [
    '查一下当前库存不足的工具',
    '有哪些 M4 规格的螺丝？',
    '30R 冲头现在库存多少？',
    '帮我找 4.2×13 螺丝能用的牙板',
  ];

  /// 新建会话。
  Future<void> _newSession() async {
    final store = AgentConversationStore.instance;
    final id = 'session-${DateTime.now().millisecondsSinceEpoch}';
    final now = DateTime.now().millisecondsSinceEpoch;
    // 作废进行中的流式任务（旧会话的 onStream 不再 setState）。
    _generation++;
    _userPickedSession = true; // 用户主动新建，_init 不得覆盖
    // 先同步更新 UI，再异步持久化会话列表（持久化失败不阻断新建）。
    if (!mounted) return;
    setState(() {
      _sessions = [
        AgentSessionMeta(id: id, title: '新对话', updatedAt: now),
        ..._sessions
      ];
      _currentSessionId = id;
      _currentTitle = '新对话';
      _messages.clear();
      _streamText = '';
      _streamReasoning = '';
      _streaming = false;
      _sending = false;
      _loaded = true;
      _pickedImages.clear();
    });
    try {
      await store
          .addSession(AgentSessionMeta(id: id, title: '新对话', updatedAt: now));
      await store.saveLastUsedSessionId(id);
    } catch (e) {
      // 持久化失败不阻断（会话仍在本页可用，下次进入可能消失）
      AppLog.log('新建会话持久化失败: $e');
    }
  }

  /// 切换会话。
  Future<void> _switchSession(String id) async {
    if (id == _currentSessionId || _sending) return;
    _generation++; // 作废进行中的流式任务
    _userPickedSession = true; // 用户主动切换，_init 不得覆盖
    setState(() {
      _currentSessionId = id;
      _currentTitle =
          _sessions.where((s) => s.id == id).map((s) => s.title).firstOrNull ??
              '新对话';
      _loaded = false;
      _streaming = false;
      _sending = false;
      _messages.clear();
    });
    // 记住上次使用的会话（下次进入恢复，不阻塞切换）。
    AgentConversationStore.instance.saveLastUsedSessionId(id);
    await _loadCurrentMessages();
  }

  /// 删除会话。
  Future<void> _deleteSession(AgentSessionMeta session) async {
    if (_sessions.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('至少保留一个会话'),
        backgroundColor: kSurface,
      ));
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('删除会话'),
        content: Text('确定删除「${session.title}」吗？其云端消息也会一并删除。'),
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
    await AgentConversationStore.instance.deleteSession(session.id);
    if (!mounted) return;
    final sessions = await AgentConversationStore.instance.loadSessions();
    setState(() {
      _sessions = sessions;
      if (_currentSessionId == session.id) {
        _currentSessionId =
            sessions.isNotEmpty ? sessions.first.id : 'session-default';
        _currentTitle = sessions.isNotEmpty ? sessions.first.title : '新对话';
        _loaded = false;
        _messages.clear();
      }
    });
    if (_currentSessionId == session.id) {
      await _loadCurrentMessages();
    }
  }

  /// 重命名会话。
  Future<void> _renameSession() async {
    final ctrl = TextEditingController(text: _currentTitle);
    final newTitle = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('重命名会话'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: kText),
          decoration: const InputDecoration(labelText: '会话标题'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: TextStyle(color: kTextDim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text('确定', style: TextStyle(color: kPrimary)),
          ),
        ],
      ),
    );
    if (newTitle == null || newTitle.isEmpty) return;
    await AgentConversationStore.instance
        .updateSession(id: _currentSessionId, title: newTitle);
    if (!mounted) return;
    setState(() {
      _currentTitle = newTitle;
      final i = _sessions.indexWhere((s) => s.id == _currentSessionId);
      if (i >= 0) _sessions[i].title = newTitle;
    });
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    final images = List<XFile>.from(_pickedImages);
    // 允许带图片时文本可为空（纯图片提问）
    if ((text.isEmpty && images.isEmpty) || _sending) return;
    _input.clear();
    setState(() => _pickedImages.clear());
    final userMsg = AgentMessage(role: 'user', content: text, images: images);
    setState(() {
      _messages.add(userMsg);
      _streaming = true;
      _streamText = '';
      _streamReasoning = '';
      _sending = true;
    });
    _scrollToBottom();
    final sid = _currentSessionId;
    // 云端持久化用户消息（不阻塞发送；失败仅记录，不打断发送）。
    AgentConversationStore.instance.append(sid, userMsg).catchError((e) {
      AppLog.log('持久化用户消息失败: $e');
      return false;
    });
    // 更新会话标题（第一条用户消息）与时间
    if (_currentTitle == '新对话' && text.isNotEmpty) {
      final title = text.length > 20 ? '${text.substring(0, 20)}…' : text;
      await AgentConversationStore.instance.updateSession(
          id: sid,
          title: title,
          updatedAt: DateTime.now().millisecondsSinceEpoch);
      if (!mounted) return;
      setState(() {
        _currentTitle = title;
        final i = _sessions.indexWhere((s) => s.id == sid);
        if (i >= 0) {
          _sessions[i].title = title;
          _sessions[i].updatedAt = DateTime.now().millisecondsSinceEpoch;
        }
      });
    }

    // 先插入一条空的 assistant 消息占位，流式填充
    setState(() {
      _messages.add(const AgentMessage(role: 'assistant', content: ''));
    });
    await _doChat(question: text, sid: sid, images: images);
  }

  /// 真正的聊天请求（前置占位已插入）：配置校验 + 流式 + 落库。
  Future<void> _doChat({
    required String question,
    required String sid,
    List<XFile> images = const [],
  }) async {
    // 捕获当前会话令牌：若期间用户新建/切换/清空会话（_generation 自增），
    // 本任务的流式与落库全部放弃，避免污染新会话。
    final gen = _generation;
    AgentConfig config;
    if (_activeConfig != null && _activeConfig!.isConfigured) {
      config = _activeConfig!;
    } else {
      config = await AgentConfigStore.instance.load();
    }
    if (!config.isConfigured) {
      if (!mounted) return;
      setState(() {
        _replaceLastMessage(const AgentMessage(
          role: 'assistant',
          content: 'AI 服务未配置。请点击右上角设置，添加并选择一份配置。',
        ));
        _streaming = false;
        _sending = false;
      });
      _scrollToBottom();
      return;
    }

    try {
      // 历史（不含最后一条空占位与本次用户消息）。
      // _messages 尾部 = [...历史, 本次userMsg, 空assistant占位]；
      // chat 会再把 question 作为本条 user 消息发送，若这里保留本次 userMsg
      // 会造成同一条用户消息被传给 AI 两次（AI 误以为「用户强调了两次」）。
      final history = _messages.length >= 2
          ? _messages.take(_messages.length - 2).toList()
          : const <AgentMessage>[];
      final result = await AgentService.instance.chat(
        config: config,
        history: history,
        question: question,
        images: images,
        onStream: ({required text, required isReasoning}) {
          // 会话已切换/新建：放弃旧流式增量。
          if (!mounted || gen != _generation) return;
          setState(() {
            if (isReasoning) {
              _streamReasoning += text;
            } else {
              _streamText += text;
            }
          });
          _scrollToBottom();
        },
      );
      if (!mounted || gen != _generation) return;
      final answer = _withChangeSummary(result.answer, result.changeResults);
      final assistantMsg = AgentMessage(
          role: 'assistant', content: answer, reasoning: result.reasoning);
      setState(() {
        _replaceLastMessage(assistantMsg);
        _streaming = false;
        _sending = false;
        // 高风险变更（删除/导入等）展示待确认卡片，用户确认后执行。
        _pendingChanges = result.pendingChanges;
      });
      _scrollToBottom();
      // 云端持久化助手回复（确保落库，避免编辑重发后顺序错乱）。
      await AgentConversationStore.instance.append(sid, assistantMsg);
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _replaceLastMessage(AgentMessage(
          role: 'assistant',
          content: '调用失败：$e',
        ));
        _streaming = false;
        _sending = false;
      });
      _scrollToBottom();
    }
  }

  /// 安全替换最后一条消息：会话被清空/切换时直接追加（避免越界崩溃）。
  void _replaceLastMessage(AgentMessage message) {
    if (_messages.isEmpty) {
      _messages.add(message);
    } else {
      _messages[_messages.length - 1] = message;
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      // animateTo 在 ScrollController detach 边界可能抛异常（ListView 与
      // emptyState 切换时同帧 detach），加保护避免渲染死锁/区域黑屏。
      try {
        if (_scroll.position.maxScrollExtent <= 0) return;
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      } catch (_) {
        // 忽略滚动异常，不影响会话操作
      }
    });
  }

  /// 把已执行的变更结果追加到回答末尾（含失败提示）。
  String _withChangeSummary(String answer, List<AgentChangeResult> results) {
    if (results.isEmpty) return answer;
    final lines = <String>[];
    var ok = 0;
    var fail = 0;
    for (final r in results) {
      if (r.success) {
        ok++;
        lines.add('- ✅ ${r.message}');
      } else {
        fail++;
        lines.add('- ⚠️ ${r.message}');
      }
    }
    final buffer = StringBuffer(answer);
    buffer.write('\n\n**数据变更结果**（成功 $ok，失败 $fail）：\n');
    buffer.write(lines.join('\n'));
    return buffer.toString();
  }

  /// 用户确认执行待确认的高风险变更。
  Future<void> _confirmPendingChanges() async {
    if (_pendingChanges.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _pendingApplying = true;
    });
    try {
      final results =
          await AgentChangeExecutor.instance.execute(_pendingChanges);
      final pending = _pendingChanges;
      setState(() {
        _pendingChanges = [];
        _pendingApplying = false;
        _sending = false;
      });
      // 把执行结果追加到当前最后一条 AI 消息，并重建云端消息保持一致。
      final summary = _withChangeSummary('', results);
      if (summary.isNotEmpty && _messages.isNotEmpty) {
        final last = _messages.last;
        final updated = AgentMessage(
          role: last.role,
          content: '${last.content}\n${summary.trim()}',
          reasoning: last.reasoning,
        );
        _replaceLastMessage(updated);
        await AgentConversationStore.instance
            .rebuildSession(_currentSessionId, List.of(_messages));
      }
      if (pending.isNotEmpty) _scrollToBottom();
    } catch (e) {
      setState(() {
        _pendingApplying = false;
        _sending = false;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('确认变更执行失败：$e'),
          backgroundColor: kSurface,
        ));
      }
    }
  }

  /// 取消待确认的变更。
  void _dismissPendingChanges() {
    setState(() => _pendingChanges = []);
  }

  /// 待确认变更卡片（渲染在输入框上方）。
  Widget _pendingChangesCard() {
    if (_pendingChanges.isEmpty) return const SizedBox.shrink();
    final changes = _pendingChanges;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kWarn, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: kWarn, size: 18),
              const SizedBox(width: 6),
              Text('检测到 ${changes.length} 条待确认变更',
                  style: TextStyle(
                      color: kText, fontSize: 13, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 8),
          for (final c in changes)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '• ${_changeLabel(c)}',
                style: TextStyle(color: kTextDim, fontSize: 12),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _pendingApplying ? null : _dismissPendingChanges,
                  child: const Text('取消'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: _pendingApplying ? null : _confirmPendingChanges,
                  child: _pendingApplying
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('确认执行'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _changeLabel(AgentChange c) {
    final op = switch (c.operation) {
      'add' => '新增',
      'update' => '修改',
      'delete' => '删除',
      'import' => '导入',
      'add_knowledge' => '添加知识库',
      'remove_knowledge' => '删除知识库',
      _ => c.operation,
    };
    final fields = c.fields.entries.map((e) => '${e.key}=${e.value}').join('，');
    return '$op「${c.table}」${fields.isEmpty ? '' : '（$fields）'}';
  }

  void _clearChat() {
    _generation++; // 作废进行中的流式任务
    setState(() {
      _messages.clear();
      _streamText = '';
      _streamReasoning = '';
      _streaming = false;
      _sending = false;
      _pendingChanges = [];
      _pendingApplying = false;
    });
    // 同步清空当前会话云端（失败仅记录）。
    AgentConversationStore.instance
        .clearMessages(_currentSessionId)
        .catchError((e) {
      AppLog.log('清空云端消息失败: $e');
      return false;
    });
  }

  /// 复制消息内容到剪贴板。
  Future<void> _copy(AgentMessage message) async {
    final text = message.content;
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: const Text('已复制'),
      backgroundColor: kSurface,
    ));
  }

  /// 重试：重新生成最后一条 AI 回复（用其对应的上一条用户消息重新发送）。
  Future<void> _retry() async {
    if (_sending || _messages.isEmpty) return;
    // 找到最后一条 assistant 消息
    var lastAi = -1;
    for (var i = _messages.length - 1; i >= 0; i--) {
      if (_messages[i].role == 'assistant') {
        lastAi = i;
        break;
      }
    }
    if (lastAi < 0) return;
    // 找到该 AI 消息之前的最后一条 user 消息作为重试问题
    var question = '';
    for (var i = lastAi - 1; i >= 0; i--) {
      if (_messages[i].role == 'user') {
        question = _messages[i].content;
        break;
      }
    }
    if (question.isEmpty) return;
    // 删除该 AI 消息（含其 thinking 状态），重新发送
    setState(() {
      _messages.removeRange(lastAi, _messages.length);
      _streamText = '';
      _streamReasoning = '';
    });
    await _sendWithQuestion(question);
  }

  /// 编辑重发：弹出编辑框修改用户消息内容，然后把编辑后的内容作为
  /// 一条新用户消息追加发送（保留原记录，不清空/重建会话）。
  /// 用户预期：重发 = 追加新记录，而不是删除原消息及之后的所有消息。
  Future<void> _editAndResend(int userIndex) async {
    if (_sending) return;
    final original = _messages[userIndex].content;
    final ctrl = TextEditingController(text: original);
    final newText = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        title: const Text('编辑并重发'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          minLines: 2,
          maxLines: 6,
          style: TextStyle(color: kText),
          decoration: const InputDecoration(labelText: '问题'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: TextStyle(color: kTextDim)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: FilledButton.styleFrom(backgroundColor: kPrimary),
            child: const Text('发送', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    // 只要用户点了发送（内容非空），即视为有意重发：即使内容与原文本一致，
    // 也应追加一条新消息（保留原记录），而非静默返回。
    if (newText == null || newText.isEmpty) return;
    // 直接追加发送（保留原记录，不清空/重建会话）。
    await _sendWithQuestion(newText);
  }

  /// 用指定问题发送（供重试复用；会先追加 user 消息）。
  Future<void> _sendWithQuestion(String question) async {
    final text = question.trim();
    if (text.isEmpty || _sending) return;
    final userMsg = AgentMessage(role: 'user', content: text);
    setState(() {
      _messages.add(userMsg);
      _streaming = true;
      _streamText = '';
      _streamReasoning = '';
      _sending = true;
    });
    _scrollToBottom();
    final sid = _currentSessionId;
    // 编辑重发/重试场景：await 确保新消息先落库，避免与云端重建时序错乱。
    await AgentConversationStore.instance.append(sid, userMsg);
    // 空占位
    setState(() {
      _messages.add(const AgentMessage(role: 'assistant', content: ''));
    });
    await _doChat(question: text, sid: sid);
  }

  /// 会话切换弹层。
  Future<void> _openSessionSwitcher() async {
    if (_switchingSession) return; // 防重入：处理中忽略再次打开
    _switchingSession = true;
    try {
      final action = await showModalBottomSheet<_SessionAction>(
        context: context,
        backgroundColor: kSurface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (ctx) => _SessionSheet(
          sessions: _sessions,
          currentId: _currentSessionId,
          onNew: () => Navigator.pop(ctx, const _SessionAction.newSession()),
          onSwitch: (id) => Navigator.pop(ctx, _SessionAction.switchTo(id)),
          onDelete: (s) async {
            Navigator.pop(ctx);
            await _deleteSession(s);
          },
          onRename: () {
            Navigator.pop(ctx);
            _renameSession();
          },
        ),
      );
      if (action == null || !mounted) return;
      // 等 bottom sheet 退场动画结束再重建会话界面，避免退场帧与
      // setState 重建交错导致 _scroll 在 detach/attach 边界卡死/黑屏。
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted) return;
      if (action.type == 'new') {
        await _newSession();
      } else if (action.type == 'switch' && action.sessionId != null) {
        await _switchSession(action.sessionId!);
      }
    } catch (e) {
      AppLog.log('会话切换/新建异常: $e');
    } finally {
      _switchingSession = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        title: InkWell(
          onTap: _openSessionSwitcher,
          borderRadius: BorderRadius.circular(8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(_currentTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: kText, fontSize: 16)),
              ),
              const SizedBox(width: 2),
              Icon(Icons.keyboard_arrow_down, color: kTextDim, size: 20),
            ],
          ),
        ),
        actions: [
          if (_messages.isNotEmpty)
            IconButton(
              tooltip: '清空对话',
              icon: Icon(Icons.delete_outline, color: kTextDim),
              onPressed: _clearChat,
            ),
          IconButton(
            tooltip: '知识库',
            icon: Icon(Icons.book_outlined, color: kTextDim),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AgentKnowledgePage()),
              );
            },
          ),
          IconButton(
            tooltip: '设置',
            icon: Icon(Icons.settings_outlined, color: kTextDim),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AgentSettingsPage()),
              );
              // 设置页可能改了配置，刷新
              final config = await AgentConfigStore.instance.load();
              if (!mounted) return;
              setState(() => _activeConfig = config);
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: _messageList()),
          _composer(),
        ],
      ),
    );
  }

  Widget _messageList() {
    if (_messages.isEmpty) {
      if (!_loaded) {
        // 会话加载中
        return Center(
          child: CircularProgressIndicator(strokeWidth: 2, color: kPrimary),
        );
      }
      return _emptyState();
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      itemCount: _messages.length + (_streaming ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == _messages.length && _streaming) {
          // 流式占位（当前正在生成，但占位已插入消息列表，故不会到这）
          return const SizedBox.shrink();
        }
        return _MessageBubble(
          message: _messages[i],
          isLast: i == _messages.length - 1,
          isStreaming: _streaming && i == _messages.length - 1,
          streamingText: _messages[i].role == 'assistant' &&
                  _streaming &&
                  i == _messages.length - 1
              ? _streamText
              : null,
          streamingReasoning: _messages[i].role == 'assistant' &&
                  _streaming &&
                  i == _messages.length - 1
              ? _streamReasoning
              : null,
          onCopy: () => _copy(_messages[i]),
          onRetry: _messages[i].role == 'assistant' && i == _messages.length - 1
              ? _retry
              : null,
          onEdit: _messages[i].role == 'user' ? () => _editAndResend(i) : null,
        );
      },
    );
  }

  Widget _emptyState() {
    // 空状态也用 ListView.builder(controller: _scroll)，与消息列表 widget 类型
    // 完全一致，切换时 Flutter 复用同一 Element，_scroll 永不同帧 detach
    // （否则 ListView <-> 其他容器切换会让 _scroll 在退场动画帧被 detach，
    //  流式残留的 _scrollToBottom animateTo 在边界抛异常 → 消息区卡死/黑屏）。
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(20, 40, 20, 20),
      itemCount: 1,
      itemBuilder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: kPrimary.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(Icons.auto_awesome, color: kPrimary, size: 28),
          ),
          const SizedBox(height: 16),
          Text('模具管理 AI 助手',
              style: TextStyle(
                  color: kText, fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('问我关于螺丝规格、库存、工具配模的问题',
              style: TextStyle(color: kTextDim, fontSize: 14)),
          const SizedBox(height: 28),
          Text('试试这样问',
              style: TextStyle(
                  color: kTextDim, fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          for (final s in _suggestions)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _send(s),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: kSurface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: kBorder),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.chat_bubble_outline,
                          color: kPrimary, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(s,
                            style: TextStyle(color: kText, fontSize: 13.5)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _composer() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 待确认变更卡片（删除/导入等高风险操作需用户确认）。
        _pendingChangesCard(),
        Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          decoration: BoxDecoration(
            color: kSurface,
            border: Border(top: BorderSide(color: kBorder)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 已选图片预览区
                if (_pickedImages.isNotEmpty) ...[
                  SizedBox(
                    height: 64,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final file in _pickedImages)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Stack(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: _XFileImage(
                                    file,
                                    width: 64,
                                    height: 64,
                                  ),
                                ),
                                Positioned(
                                  top: 2,
                                  right: 2,
                                  child: InkWell(
                                    onTap: () {
                                      setState(() {
                                        _pickedImages.remove(file);
                                      });
                                    },
                                    child: Container(
                                      decoration: const BoxDecoration(
                                        color: Colors.black54,
                                        shape: BoxShape.circle,
                                      ),
                                      padding: const EdgeInsets.all(2),
                                      child: const Icon(Icons.close,
                                          color: Colors.white, size: 14),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // 图片选择按钮
                    IconButton(
                      tooltip: '添加图片',
                      icon: Icon(Icons.add_photo_alternate_outlined,
                          color: kTextDim, size: 22),
                      onPressed: _sending ? null : _pickImage,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: TextField(
                        controller: _input,
                        style: TextStyle(color: kText, fontSize: 15),
                        minLines: 1,
                        maxLines: 4,
                        decoration: InputDecoration(
                          hintText:
                              _pickedImages.isNotEmpty ? '描述图片或提问…' : '输入问题…',
                          hintStyle: TextStyle(color: kTextDim),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          filled: true,
                          fillColor: kBg,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(20),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onSubmitted: (_) => _send(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 42,
                      height: 42,
                      child: FilledButton(
                        onPressed: _sending ? null : _send,
                        style: FilledButton.styleFrom(
                          backgroundColor: kPrimary,
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(21)),
                        ),
                        child: _sending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.arrow_upward,
                                color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 会话切换弹层的操作结果。
class _SessionAction {
  final String type; // new | switch
  final String? sessionId;
  const _SessionAction._(this.type, this.sessionId);
  const _SessionAction.newSession() : this._('new', null);
  const _SessionAction.switchTo(String id) : this._('switch', id);
}

/// 会话列表弹层。
class _SessionSheet extends StatelessWidget {
  final List<AgentSessionMeta> sessions;
  final String currentId;
  final VoidCallback onNew;
  final ValueChanged<String> onSwitch;
  final ValueChanged<AgentSessionMeta> onDelete;
  final VoidCallback onRename;

  const _SessionSheet({
    required this.sessions,
    required this.currentId,
    required this.onNew,
    required this.onSwitch,
    required this.onDelete,
    required this.onRename,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Text('会话',
                    style: TextStyle(
                        color: kText,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
                const Spacer(),
                TextButton.icon(
                  onPressed: onRename,
                  icon: Icon(Icons.drive_file_rename_outline,
                      color: kTextDim, size: 16),
                  label: Text('重命名当前',
                      style: TextStyle(color: kTextDim, fontSize: 13)),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: sessions.length,
              itemBuilder: (context, i) {
                final s = sessions[i];
                final active = s.id == currentId;
                return ListTile(
                  leading: Icon(
                    active ? Icons.chat : Icons.chat_bubble_outline,
                    color: active ? kPrimary : kTextDim,
                    size: 20,
                  ),
                  title: Text(s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: kText,
                          fontSize: 14,
                          fontWeight:
                              active ? FontWeight.w600 : FontWeight.w400)),
                  trailing: IconButton(
                    icon: Icon(Icons.delete_outline, color: kTextDim, size: 20),
                    onPressed: () => onDelete(s),
                  ),
                  onTap: () => onSwitch(s.id),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onNew,
                style: FilledButton.styleFrom(backgroundColor: kPrimary),
                icon: const Icon(Icons.add),
                label: const Text('新建会话'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单条消息气泡：AI 左侧（Markdown + 思考折叠），用户右侧。
class _MessageBubble extends StatelessWidget {
  final AgentMessage message;
  final bool isLast;
  final bool isStreaming;
  final String? streamingText;
  final String? streamingReasoning;
  final VoidCallback? onCopy;
  final VoidCallback? onRetry;
  final VoidCallback? onEdit;

  const _MessageBubble({
    required this.message,
    required this.isLast,
    required this.isStreaming,
    this.streamingText,
    this.streamingReasoning,
    this.onCopy,
    this.onRetry,
    this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == 'user';
    final content = streamingText ?? message.content;
    final reasoning = streamingReasoning ?? message.reasoning;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isUser) ...[
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: kPrimary.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.auto_awesome, color: kPrimary, size: 18),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 300),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: isUser ? kPrimary.withValues(alpha: 0.85) : kSurface,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(isUser ? 14 : 4),
                  topRight: Radius.circular(isUser ? 4 : 14),
                  bottomLeft: const Radius.circular(14),
                  bottomRight: const Radius.circular(14),
                ),
                border: isUser ? null : Border.all(color: kBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 用户消息的本地图片
                  if (isUser && message.images.isNotEmpty) ...[
                    for (final file in message.images)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: _XFileImage(
                            file,
                            width: 200,
                          ),
                        ),
                      ),
                  ],
                  if (reasoning != null && reasoning.isNotEmpty) ...[
                    _reasoningBlock(reasoning),
                    const SizedBox(height: 6),
                  ],
                  if (content.isEmpty && isUser == false)
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: kPrimary),
                    )
                  else
                    isUser
                        ? SelectableText(content,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 14.5))
                        // 无 markdown 语法时用 SelectableText：flutter_markdown 的
                        // selectable 会把内容拆成多个 span，导致无法跨行选择、
                        // 全选只复制当前行；纯文本用 SelectableText 才能真正跨行选中。
                        : _isMarkdown(content)
                            ? SelectionArea(
                                // SelectionArea 支持跨 widget 选中，解决 markdown
                                // 拆成多个 span 导致无法跨行全选的问题。
                                child: MarkdownBody(
                                  data: content,
                                  selectable: true,
                                  styleSheet: MarkdownStyleSheet(
                                    p: TextStyle(color: kText, fontSize: 14),
                                    code: TextStyle(
                                      backgroundColor:
                                          kBg.withValues(alpha: 0.6),
                                      color: kWarn,
                                      fontSize: 12.5,
                                    ),
                                    codeblockDecoration: BoxDecoration(
                                      color: kBg.withValues(alpha: 0.6),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    tableBorder:
                                        TableBorder.all(color: kBorder),
                                    tableHead: TextStyle(
                                      color: kText,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    tableBody: TextStyle(color: kText),
                                  ),
                                ),
                              )
                            : SelectableText(
                                content,
                                style: TextStyle(
                                    color: kText, fontSize: 14, height: 1.5),
                              ),
                  // 操作行：复制（用户/AI 均可），重试（仅最后一条 AI，非流式时）
                  if (!isStreaming)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (onEdit != null)
                            _actionIcon(
                              icon: Icons.edit_outlined,
                              tooltip: '编辑重发',
                              onTap: onEdit,
                            ),
                          _actionIcon(
                            icon: Icons.copy_outlined,
                            tooltip: '复制',
                            onTap: () => onCopy?.call(),
                          ),
                          if (onRetry != null)
                            _actionIcon(
                              icon: Icons.refresh,
                              tooltip: '重试',
                              onTap: onRetry,
                            ),
                        ],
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

  Widget _actionIcon({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    final color = message.role == 'user' ? Colors.white70 : kTextDim;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Tooltip(
          message: tooltip,
          child: Icon(icon, color: color, size: 15),
        ),
      ),
    );
  }

  Widget _reasoningBlock(String reasoning) {
    return _ReasoningBlock(reasoning: reasoning);
  }

  /// 判断文本是否包含 markdown 语法（代码块、表格、列表、标题、粗体等）。
  /// 含 markdown 用 MarkdownBody 保留格式化；纯文本用 SelectableText 以便跨行选择。
  static bool _isMarkdown(String text) {
    if (text.contains('```') || text.contains('~~~')) return true; // 代码块
    if (RegExp(r'(^|\n)\s*\|.*\|').hasMatch(text)) return true; // 表格
    if (RegExp(r'(^|\n)\s*[-*+]\s+').hasMatch(text)) return true; // 无序列表
    if (RegExp(r'(^|\n)\s*\d+[.)]\s+').hasMatch(text)) return true; // 有序列表
    if (RegExp(r'(^|\n)\s*#{1,6}\s+').hasMatch(text)) return true; // 标题
    if (RegExp(r'\*\*.*\*\*').hasMatch(text)) return true; // 粗体
    if (RegExp(r'^\s*>').hasMatch(text)) return true; // 引用
    return false;
  }
}

/// 思考过程块：默认折叠，点击标题展开/收起（对齐主流移动端 AI 工具）。
class _ReasoningBlock extends StatefulWidget {
  final String reasoning;
  const _ReasoningBlock({required this.reasoning});

  @override
  State<_ReasoningBlock> createState() => _ReasoningBlockState();
}

class _ReasoningBlockState extends State<_ReasoningBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: kBg.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(4),
            child: Row(
              children: [
                Icon(Icons.psychology_outlined, color: kTextDim, size: 13),
                const SizedBox(width: 4),
                Expanded(
                  child: Text('思考过程',
                      style: TextStyle(color: kTextDim, fontSize: 11.5)),
                ),
                AnimatedRotation(
                  turns: _expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: Icon(Icons.keyboard_arrow_down,
                      color: kTextDim, size: 16),
                ),
              ],
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(widget.reasoning,
                  style:
                      TextStyle(color: kTextDim, fontSize: 11.5, height: 1.4)),
            ),
            crossFadeState: _expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 150),
          ),
        ],
      ),
    );
  }
}

/// 本地图片展示（XFile → bytes → Image.memory）。
/// io 与 Web 双端通用：Web 端 XFile 为 Blob 引用，readAsBytes 可直接读取。
class _XFileImage extends StatelessWidget {
  final XFile file;
  final double? width;
  final double? height;

  const _XFileImage(
    this.file, {
    this.width,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: file.readAsBytes(),
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null) {
          return Container(
            width: width,
            height: height ?? 64,
            color: kSurface,
            child: const Center(
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.grey),
              ),
            ),
          );
        }
        return Image.memory(
          bytes,
          width: width,
          height: height,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        );
      },
    );
  }
}
