/// AI 知识库管理页（云端 agent_knowledge 表，PC/移动端共用）。
/// 查看/添加/删除知识条目；数据云端为真源，AI 回答时会参考。
library;

import 'package:flutter/material.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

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
    TDToast.showText('当前离线，仅可浏览', context: context);
  }

  Future<void> _add() async {
    final text = _input.text.trim();
    if (text.isEmpty || _saving) return;
    setState(() => _saving = true);
    final ok = await AgentKnowledgeStore.instance.add(text);
    if (!mounted) return;
    setState(() => _saving = false);
    TDToast.showText(
      ok ? '已添加到知识库，之后回答都会参考' : '添加失败（云端不可用）',
      context: context,
    );
    if (ok) {
      _input.clear();
      await _load();
    }
  }

  Future<void> _remove(String entry) async {
    await showDialog(
      context: context,
      builder: (ctx) => TDConfirmDialog(
        title: '删除知识条目',
        content: '删除这条知识？删除后 AI 将不再参考它。\n\n"$entry"',
        buttonText: '删除',
        showCloseButton: true,
        action: () {
          Navigator.pop(ctx);
          _doRemove(entry);
        },
      ),
    );
  }

  Future<void> _doRemove(String entry) async {
    final ok = await AgentKnowledgeStore.instance.remove(entry);
    if (!mounted) return;
    TDToast.showText(ok ? '已删除' : '删除失败（云端不可用）', context: context);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: TDNavBar(
        title: 'AI 知识库',
        backgroundColor: kSurface,
        titleColor: kText,
        backIconColor: kText,
        useDefaultBack: true,
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: TDLoading(size: TDLoadingSize.small))
                : _items.isEmpty
                    ? const Center(
                        child: TDEmpty(emptyText: '暂无内容，下方添加知识条目。'),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                        children: [
                          TDCellGroup(
                            theme: TDCellGroupTheme.cardTheme,
                            cells: [
                              for (var i = 0; i < _items.length; i++)
                                _buildCell(i, _items[i]),
                            ],
                          ),
                        ],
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
                    child: TDInput(
                      controller: _input,
                      hintText: '输入要保存的知识，例如：ST2.0 最接近 ST1.9 与 ST2.2',
                      maxLines: 3,
                      maxLength: 5000,
                      needClear: false,
                      showBottomDivider: false,
                      backgroundColor: kBg,
                      textStyle: TextStyle(color: kText, fontSize: 14),
                      hintTextStyle: TextStyle(color: kTextDim, fontSize: 14),
                      cursorColor: kPrimary,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ValueListenableBuilder<bool>(
                    valueListenable: ConnectivityService.instance.onlineNotifier,
                    builder: (context, online, _) => _buildAddButton(online),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 单条知识：序号徽标（左）+ 全文（可换行）+ 删除（右）。
  TDCell _buildCell(int index, String entry) {
    return TDCell(
      leftIconWidget: Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: kPrimary.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text('${index + 1}',
            style: TextStyle(
                color: kPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600)),
      ),
      titleWidget: Text(entry,
          style: TextStyle(color: kText, fontSize: 13.5, height: 1.6)),
      rightIconWidget: IconButton(
        tooltip: '删除',
        icon: Icon(Icons.delete_outline, color: kTextDim, size: 20),
        onPressed: () => _remove(entry),
      ),
    );
  }

  /// 添加按钮：保存中显示加载；离线时点按提示。
  Widget _buildAddButton(bool online) {
    if (_saving) {
      return const TDButton(
        type: TDButtonType.fill,
        theme: TDButtonTheme.primary,
        size: TDButtonSize.small,
        child: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
              strokeWidth: 2, color: kCardLight),
        ),
      );
    }
    if (!online) {
      return TDButton(
        text: '离线',
        type: TDButtonType.outline,
        theme: TDButtonTheme.defaultTheme,
        size: TDButtonSize.small,
        onTap: () => _offlineTip(context),
      );
    }
    return TDButton(
      text: '添加',
      type: TDButtonType.fill,
      theme: TDButtonTheme.primary,
      size: TDButtonSize.small,
      onTap: _add,
    );
  }
}

