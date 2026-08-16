/// 冲头页：搜索 + 冲头卡片列表（信息 + 当前库存 + 安全库存 + 状态），对齐桌面端 Punch 页。
library;

import 'package:flutter/material.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/punch_entry_service.dart';
import '../services/sync_service.dart';
import '../utils/die_normalize.dart';
import '../utils/search_filter.dart';
import 'detail_sheet.dart';
import 'punch_form_page.dart';
import 'punch_in_form_page.dart';
import 'punch_out_form_page.dart';
import 'theme.dart';

class PunchPage extends StatefulWidget {
  const PunchPage({super.key});

  @override
  State<PunchPage> createState() => _PunchPageState();
}

class _PunchPageState extends State<PunchPage> {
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
      final rows = await DbService.instance.punchWithStock();
      if (!mounted) return;
      setState(() {
        _rows = rows;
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
    final kw = _kw.trim();
    return _rows
        .where((r) =>
            rowMatches(r, kw, fields: ['name', 'spec', 'material', 'id']) ||
            // 冲头简写↔全写兼容：搜「20P」能命中「JMP M20」。
            matchPunchNames('${r['name'] ?? ''}', kw))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(title: const Text('冲头')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              controller: _search,
              style: const TextStyle(color: kText),
              decoration: InputDecoration(
                hintText: '搜索名称 / 规格 / 材质',
                prefixIcon: const Icon(Icons.search, color: kTextDim),
                suffixIcon: _kw.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear, color: kTextDim),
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
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showEntryMenu,
        backgroundColor: kPrimary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('录入'),
      ),
    );
  }

  /// 录入菜单：新增冲头 / 入库 / 领用。
  void _showEntryMenu() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('冲头录入',
                    style: TextStyle(
                        color: kText, fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.gesture, color: kPunch),
              title: const Text('新增冲头'),
              subtitle: const Text('添加新的冲头主记录'),
              onTap: () {
                Navigator.of(ctx).pop();
                _openForm(const PunchFormPage());
              },
            ),
            ListTile(
              leading: const Icon(Icons.south_west, color: kPrimary),
              title: const Text('冲头入库'),
              subtitle: const Text('记录冲头到货入库'),
              onTap: () {
                Navigator.of(ctx).pop();
                _openForm(const PunchInFormPage());
              },
            ),
            ListTile(
              leading: const Icon(Icons.north_east, color: kWarn),
              title: const Text('冲头领用'),
              subtitle: const Text('记录冲头领用出库'),
              onTap: () {
                Navigator.of(ctx).pop();
                _openForm(const PunchOutFormPage());
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _openForm(Widget page) async {
    final changed = await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => page));
    if (changed == true && mounted) _load();
  }

  /// 长按冲头卡片：编辑 / 删除。
  void _showCardMenu(Map<String, Object?> row) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit, color: kPrimary),
              title: const Text('编辑冲头'),
              onTap: () {
                Navigator.of(ctx).pop();
                _editPunch(row);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: kDanger),
              title: const Text('删除冲头'),
              onTap: () {
                Navigator.of(ctx).pop();
                _deletePunch(row);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _editPunch(Map<String, Object?> row) async {
    final changed = await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PunchFormPage(existing: row)),
    );
    if (changed == true && mounted) _load();
  }

  Future<void> _deletePunch(Map<String, Object?> row) async {
    final name = '${row['name'] ?? ''}'.trim();
    final label = name.isEmpty ? '${row['id'] ?? ''}' : name;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除冲头'),
        content: Text('确定删除「$label」？此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消', style: TextStyle(color: kTextDim)),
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
      await PunchEntryService.instance.deletePunch('${row['id'] ?? ''}');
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
      return const Center(child: CircularProgressIndicator(color: kPrimary));
    }
    if (_error.isNotEmpty) {
      return _errorView();
    }
    if (rows.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.inbox_outlined, color: kTextDim, size: 48),
            SizedBox(height: 12),
            Text('暂无数据', style: TextStyle(color: kTextDim)),
          ],
        ),
      );
    }
    return RefreshIndicator(
      color: kPrimary,
      onRefresh: _load,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 4, bottom: 20),
        itemCount: rows.length,
        itemBuilder: (context, i) {
          final r = rows[i];
          return _PunchCard(
            row: r,
            onTap: () {
              showToolDetail(context, Tables.punchInfo, r);
            },
            onLongPress: () => _showCardMenu(r),
          );
        },
      ),
    );
  }

  Widget _errorView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, color: kWarn, size: 40),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(_error,
                style: const TextStyle(color: kTextDim),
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

/// 冲头卡片：名称 + 信息 + 库存（突出）+ 状态。
class _PunchCard extends StatelessWidget {
  final Map<String, Object?> row;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const _PunchCard({required this.row, required this.onTap, this.onLongPress});

  String _s(String key) => '${row[key] ?? ''}'.trim();

  @override
  Widget build(BuildContext context) {
    final name = _s('name').isEmpty ? '#${_s('id')}' : _s('name');
    final spec = _s('spec');
    final material = _s('material');
    final current = _s('currentStock');
    final safety = _s('safetyStock');
    final statusRaw = _s('stockStatus');

    final (Color color, String status) = _stockStatus(current, safety, statusRaw);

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
              Row(
                children: [
                  Expanded(
                    child: Text(name,
                        style: const TextStyle(
                            color: kText,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                  const Icon(Icons.chevron_right, color: kTextDim, size: 22),
                ],
              ),
              if (spec.isNotEmpty || material.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (spec.isNotEmpty && spec != '*') _chip('规格 $spec'),
                    if (material.isNotEmpty) _chip('材质 $material'),
                  ],
                ),
              ],
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Divider(color: kBorder, height: 1),
              ),
              Row(
                children: [
                  _kv('当前库存', current.isEmpty ? '—' : current,
                      color: color, bold: true),
                  const SizedBox(width: 20),
                  _kv('安全库存', safety.isEmpty ? '—' : safety),
                  const Spacer(),
                  _statusBadge(status, color),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  (Color, String) _stockStatus(String current, String safety, String statusRaw) {
    if (statusRaw.isNotEmpty) {
      final low = statusRaw.contains('需入库') ||
          statusRaw.contains('需订购') ||
          statusRaw.contains('缺') ||
          statusRaw.contains('低');
      return (low ? kDanger : kOk, low ? '需入库' : '安全');
    }
    if (current.isNotEmpty &&
        safety.isNotEmpty &&
        double.tryParse(current) != null &&
        double.tryParse(safety) != null) {
      final low = double.parse(current) < double.parse(safety);
      return (low ? kDanger : kOk, low ? '需入库' : '安全');
    }
    return (kTextDim, '—');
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
          style: const TextStyle(
              color: kPrimary, fontSize: 12, fontWeight: FontWeight.w500)),
    );
  }

  Widget _kv(String label, String value, {Color? color, bool bold = false}) {
    return RichText(
      text: TextSpan(
        children: [
          TextSpan(
              text: '$label ',
              style: const TextStyle(color: kTextDim, fontSize: 12.5)),
          TextSpan(
              text: value,
              style: TextStyle(
                  color: color ?? kText,
                  fontSize: bold ? 15 : 13.5,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
        ],
      ),
    );
  }

  Widget _statusBadge(String status, Color color) {
    if (status.isEmpty || status == '—') return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(status,
          style: TextStyle(
              color: color, fontSize: 11.5, fontWeight: FontWeight.w600)),
    );
  }
}
