/// AI 助手页：移动化聊天界面（参考主流移动端 AI 工具）。
/// 支持流式回复、思考过程折叠、Markdown 表格渲染、建议问题、历史会话（内存内）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../services/agent_config.dart';
import '../services/agent_service.dart';
import 'agent_settings_page.dart';
import 'theme.dart';

class AgentPage extends StatefulWidget {
  const AgentPage({super.key});

  @override
  State<AgentPage> createState() => _AgentPageState();
}

class _AgentPageState extends State<AgentPage> {
  final _messages = <AgentMessage>[];
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _sending = false;

  /// 当前流式输出的增量状态。
  String _streamText = '';
  String _streamReasoning = '';
  bool _streaming = false;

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

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty || _sending) return;
    _input.clear();
    setState(() {
      _messages.add(AgentMessage(role: 'user', content: text));
      _streaming = true;
      _streamText = '';
      _streamReasoning = '';
      _sending = true;
    });
    _scrollToBottom();

    // 先插入一条空的 assistant 消息占位，流式填充
    setState(() {
      _messages.add(const AgentMessage(role: 'assistant', content: ''));
    });

    final config = await AgentConfigStore.instance.load();
    if (!config.isConfigured) {
      setState(() {
        _messages[_messages.length - 1] = const AgentMessage(
          role: 'assistant',
          content: 'AI 服务未配置。请点击右上角设置，填写接口地址与模型。',
        );
        _streaming = false;
        _sending = false;
      });
      _scrollToBottom();
      return;
    }

    try {
      // 历史（不含最后一条空占位）
      final history =
          _messages.take(_messages.length - 1).toList();
      final (answer, reasoning) = await AgentService.instance.chat(
        config: config,
        history: history,
        question: text,
        onStream: ({required text, required isReasoning}) {
          if (!mounted) return;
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
      if (!mounted) return;
      setState(() {
        _messages[_messages.length - 1] =
            AgentMessage(role: 'assistant', content: answer, reasoning: reasoning);
        _streaming = false;
        _sending = false;
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages[_messages.length - 1] = AgentMessage(
          role: 'assistant',
          content: '调用失败：$e',
        );
        _streaming = false;
        _sending = false;
      });
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  void _clearChat() {
    setState(() {
      _messages.clear();
      _streamText = '';
      _streamReasoning = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        title: const Text('AI 助手'),
        actions: [
          if (_messages.isNotEmpty)
            IconButton(
              tooltip: '清空对话',
              icon: const Icon(Icons.delete_outline, color: kTextDim),
              onPressed: _clearChat,
            ),
          IconButton(
            tooltip: '设置',
            icon: const Icon(Icons.settings_outlined, color: kTextDim),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AgentSettingsPage()),
              );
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
    if (_messages.isEmpty) return _emptyState();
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
        );
      },
    );
  }

  Widget _emptyState() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 40, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: kPrimary.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(Icons.auto_awesome, color: kPrimary, size: 28),
          ),
          const SizedBox(height: 16),
          const Text('模具管理 AI 助手',
              style: TextStyle(
                  color: kText, fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text('问我关于螺丝规格、库存、工具配模的问题',
              style: TextStyle(color: kTextDim, fontSize: 14)),
          const SizedBox(height: 28),
          const Text('试试这样问',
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
                      const Icon(Icons.chat_bubble_outline,
                          color: kPrimary, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(s,
                            style: const TextStyle(color: kText, fontSize: 13.5)),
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
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: const BoxDecoration(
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
                style: const TextStyle(color: kText, fontSize: 15),
                minLines: 1,
                maxLines: 4,
                decoration: InputDecoration(
                  hintText: '输入问题…',
                  hintStyle: const TextStyle(color: kTextDim),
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
                    : const Icon(Icons.arrow_upward, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 单条消息气泡：AI 左侧（Markdown + 思考折叠），用户右侧。
class _MessageBubble extends StatelessWidget {
  final AgentMessage message;
  final bool isLast;
  final String? streamingText;
  final String? streamingReasoning;

  const _MessageBubble({
    required this.message,
    required this.isLast,
    this.streamingText,
    this.streamingReasoning,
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
              child: const Icon(Icons.auto_awesome, color: kPrimary, size: 18),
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
                  if (reasoning != null && reasoning.isNotEmpty) ...[
                    _reasoningBlock(reasoning),
                    const SizedBox(height: 6),
                  ],
                  if (content.isEmpty && isUser == false)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: kPrimary),
                    )
                  else
                    isUser
                        ? Text(content,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 14.5))
                        : MarkdownBody(
                            data: content,
                            selectable: true,
                            styleSheet: MarkdownStyleSheet(
                              p: const TextStyle(color: kText, fontSize: 14),
                              code: TextStyle(
                                backgroundColor: kBg.withValues(alpha: 0.6),
                                color: kWarn,
                                fontSize: 12.5,
                              ),
                              codeblockDecoration: BoxDecoration(
                                color: kBg.withValues(alpha: 0.6),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              tableBorder: TableBorder.all(color: kBorder),
                              tableHead: const TextStyle(
                                color: kText,
                                fontWeight: FontWeight.w600,
                              ),
                              tableBody: const TextStyle(color: kText),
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

  Widget _reasoningBlock(String reasoning) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: kBg.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.psychology_outlined, color: kTextDim, size: 13),
              SizedBox(width: 4),
              Text('思考过程',
                  style: TextStyle(color: kTextDim, fontSize: 11.5)),
            ],
          ),
          const SizedBox(height: 4),
          Text(reasoning,
              style: const TextStyle(color: kTextDim, fontSize: 11.5, height: 1.4)),
        ],
      ),
    );
  }
}
