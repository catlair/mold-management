/// 螺丝规格页：搜索 + 列表（突出头型/牙型/牙径/长度）。
library;

import 'package:flutter/material.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/screw_spec_entry_service.dart';
import '../services/sync_service.dart';
import '../utils/die_normalize.dart';
import '../utils/search_filter.dart';
import 'widgets/tolerance_text.dart';
import 'detail_sheet.dart';
import 'widgets/online_fab.dart';
import 'widgets/wide_grid_list.dart';
import 'screw_spec_form_page.dart';
import 'theme.dart';

class ScrewSpecPage extends StatefulWidget {
  const ScrewSpecPage({super.key});

  @override
  State<ScrewSpecPage> createState() => _ScrewSpecPageState();
}

class _ScrewSpecPageState extends State<ScrewSpecPage> {
  List<Map<String, Object?>> _rows = [];
  bool _loading = true;
  String _error = '';
  String _kw = '';
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    // 云端同步完成后自动刷新数据
    SyncService.instance.addListener(_onSync);
  }

  @override
  void dispose() {
    SyncService.instance.removeListener(_onSync);
    _search.dispose();
    super.dispose();
  }

  void _onSync() {
    if (mounted) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final rows = await DbService.instance.queryAll(Tables.screwSpec);
      // 冲头外显：真源 = 关联表，isPrimary 优先，未设取第一个关联冲头（对齐 PC 端）。
      final punches = await DbService.instance.queryAll(Tables.punchInfo);
      final rels = await DbService.instance.queryAll(Tables.punchRel);
      final primaryPunchId = <String, String>{};
      for (final r in rels) {
        final specId = '${r['screwSpecId'] ?? ''}';
        final punchId = '${r['punchId'] ?? ''}';
        if (specId.isEmpty || punchId.isEmpty) continue;
        primaryPunchId.putIfAbsent(specId, () => punchId);
      }
      for (final r in rels) {
        final specId = '${r['screwSpecId'] ?? ''}';
        final punchId = '${r['punchId'] ?? ''}';
        if ('${r['isPrimary'] ?? ''}' == 'true' && specId.isNotEmpty && punchId.isNotEmpty) {
          primaryPunchId[specId] = punchId;
        }
      }
      final punchById = {for (final p in punches) '${p['id'] ?? ''}': p};
      final decorated = rows.map((s) {
        final pid = primaryPunchId['${s['id'] ?? ''}'];
        final info = pid != null ? punchById[pid] : null;
        return {
          ...s,
          '_punchPrimaryName': '${info?['name'] ?? ''}',
        };
      }).toList();
      if (!mounted) return;
      setState(() {
        _rows = decorated;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  List<Map<String, Object?>> get _filtered {
    if (_kw.isEmpty) return _rows;
    return _rows.where((r) =>
        rowMatches(r, _kw) ||
        // 外显冲头名按简写↔全写兼容匹配（与冲头页 punchNameContains 同语义）：40p 命中 JMP M40
        punchNameContains(r['_punchPrimaryName'] as String?, _kw)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(title: const Text('螺丝规格')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              controller: _search,
              style: TextStyle(color: kText),
              decoration: InputDecoration(
                hintText: '搜索名称 / 客户 / 外部ID',
                prefixIcon: Icon(Icons.search, color: kTextDim),
                suffixIcon: _kw.isEmpty
                    ? null
                    : IconButton(
                        icon: Icon(Icons.clear, color: kTextDim),
                        onPressed: () {
                          _search.clear();
                          setState(() => _kw = '');
                        },
                      ),
              ),
              onChanged: (v) => setState(() => _kw = v.trim()),
            ),
          ),
          Expanded(child: _body(rows)),
        ],
      ),
      floatingActionButton: OnlineFab(
        onPressed: _openForm,
        icon: Icons.add,
        label: '添加规格',
      ),
    );
  }

  /// 打开新增/编辑表单。
  Future<void> _openForm([Map<String, Object?>? existing]) async {
    final changed = await Navigator.of(context).push(
      MaterialPageRoute(
          builder: (_) => ScrewSpecFormPage(existing: existing)),
    );
    if (changed == true && mounted) _load();
  }

  /// 长按卡片：编辑 / 删除。
  void _showCardMenu(Map<String, Object?> row) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.edit, color: kPrimary),
              title: const Text('编辑规格'),
              onTap: () {
                Navigator.of(ctx).pop();
                _openForm(row);
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: kDanger),
              title: const Text('删除规格'),
              onTap: () {
                Navigator.of(ctx).pop();
                _delete(row);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _delete(Map<String, Object?> row) async {
    final name = '${row['name'] ?? ''}'.trim();
    final label = name.isEmpty ? '#${row['id'] ?? ''}' : name;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除规格'),
        content: Text('确定删除「$label」？将同时清理关联的冲头/牙板记录，此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消', style: TextStyle(color: kTextDim)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: kDanger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ScrewSpecEntryService.instance.deleteScrewSpec('${row['id'] ?? ''}');
      if (!mounted) return;
      _toast('删除成功');
      _load();
    } catch (e) {
      if (!mounted) return;
      _toast('删除失败：$e', error: true);
    }
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? kDanger : kSurface,
      duration: const Duration(seconds: 2),
    ));
  }

  Widget _body(List<Map<String, Object?>> rows) {
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: kPrimary));
    }
    if (_error.isNotEmpty) {
      return _errorView();
    }
    if (rows.isEmpty) {
      return const _EmptyView();
    }
    return WideGridList(
      itemCount: rows.length,
      onRefresh: _load,
      itemBuilder: (context, i) {
        final r = rows[i];
        return _ScrewCard(
          row: r,
          onTap: () {
            showScrewDetail(context, r);
          },
          onLongPress: () => _showCardMenu(r),
        );
      },
    );
  }

  Widget _errorView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, color: kWarn, size: 40),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(_error,
                style: TextStyle(color: kTextDim),
                textAlign: TextAlign.center),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh),
            label: const Text('重试'),
          ),
        ],
      ),
    );
  }
}

/// 螺丝卡片：名称 + 规格摘要 + 全部非空字段（2 列网格）。
class _ScrewCard extends StatelessWidget {
  final Map<String, Object?> row;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const _ScrewCard({required this.row, required this.onTap, this.onLongPress});

  String _s(String key) => '${row[key] ?? ''}'.trim();

  @override
  Widget build(BuildContext context) {
    final name = _s('name').isEmpty ? '#${_s('id')}' : _s('name');
    final headType = _s('headType');
    final threadType = _s('threadType');

    // 卡片网格字段（业务顺序，非空才显示）
    final fields = <(String, String)>[
      if (_s('customer').isNotEmpty) ('客户', _s('customer')),
      if (_s('externalId').isNotEmpty) ('外部ID', _s('externalId')),
      if (_s('customerInventoryCode').isNotEmpty) ('客户库存码', _s('customerInventoryCode')),
      // 冲头/牙板始终显示：
      // '无'=不需要(以后不变)→"无需冲头/无需牙板"，避免"无"被误读为需要但未配置；
      // 空=未选择(以后会改)→"未选择"。
      // 冲头显示 = 关联表外显冲头的简写（真源=关联表，主表 punch 仅存「无/空」语义；
      // JMP M20 → 20P，无法简写保持原样，保证列表显示一致）。
      ('冲头', _s('punch') == '无'
          ? '无需冲头'
          : (_s('_punchPrimaryName').isEmpty
              ? '未选择'
              : punchShortDisplay(_s('_punchPrimaryName')))),
      ('牙板', _s('die') == '无' ? '无需牙板' : (_s('die').isEmpty ? '未选择' : _s('die'))),
      if (_s('headSize').isNotEmpty) ('头/垫片', _s('headSize')),
      if (_s('headHeight').isNotEmpty) ('头高', _s('headHeight')),
      if (_s('shankLength').isNotEmpty) ('光钉长度', _s('shankLength')),
      if (_s('wireMaterial').isNotEmpty) ('线材', _s('wireMaterial')),
      if (_s('plating').isNotEmpty) ('电镀', _s('plating')),
    ];
    final remark = _s('remark');

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 头部：名称 + 规格摘要 + 箭头
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name,
                            style: TextStyle(
                                color: kText,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right,
                      color: kTextDim, size: 22),
                ],
              ),
              // 头型/牙型标签
              if (headType.isNotEmpty || threadType.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (headType.isNotEmpty) _chip('头型 $headType'),
                      if (threadType.isNotEmpty) _chip('牙型 $threadType'),
                    ],
                  ),
                ),
              if (fields.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Divider(color: kBorder, height: 1),
                ),
                // 2 列字段网格
                _fieldGrid(fields),
              ],
              if (remark.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Divider(color: kBorder, height: 1),
                ),
                Text('备注：$remark',
                    style: TextStyle(
                        color: kTextDim, fontSize: 12.5, height: 1.4)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: kPrimary.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: kPrimary.withValues(alpha: 0.35)),
      ),
      child: Text(text,
          style: TextStyle(
              color: kPrimary, fontSize: 12, fontWeight: FontWeight.w500)),
    );
  }

  Widget _fieldGrid(List<(String, String)> fields) {
    final rows = <Widget>[];
    for (var i = 0; i < fields.length; i += 2) {
      rows.add(Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _kv(fields[i].$1, fields[i].$2)),
          if (i + 1 < fields.length)
            Expanded(child: _kv(fields[i + 1].$1, fields[i + 1].$2)),
        ],
      ));
    }
    return Column(
      children: List.generate(rows.length * 2 - 1, (i) {
        if (i.isOdd) return const SizedBox(height: 7);
        return rows[i ~/ 2];
      }),
    );
  }

  Widget _kv(String label, String value) {
    final children = <InlineSpan>[
      TextSpan(
          text: '$label ',
          style: TextStyle(color: kTextDim, fontSize: 12.5)),
      ToleranceText.asInlineSpan(value,
          valueStyle:
              TextStyle(color: kText, fontSize: 13, fontWeight: FontWeight.w500),
          smallStyle: TextStyle(
              color: kText, fontSize: 9.5, height: 1.0, fontWeight: FontWeight.w400)),
    ];
    return Text.rich(
      TextSpan(children: children),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _EmptyView extends StatelessWidget {
  const _EmptyView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.inbox_outlined, color: kTextDim, size: 48),
          const SizedBox(height: 12),
          Text('暂无数据', style: TextStyle(color: kTextDim)),
          const SizedBox(height: 8),
          Text('请在首页点击「同步」从坚果云拉取数据',
              style: TextStyle(color: kTextDim, fontSize: 12)),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(context).popUntil((r) => r.isFirst);
            },
            icon: const Icon(Icons.home, size: 18),
            label: const Text('返回首页'),
          ),
        ],
      ),
    );
  }
}
