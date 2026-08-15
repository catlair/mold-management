/// 通用业务列表页：显示某张表的数据（支持搜索 + 详情弹层）。
/// 若该表在 [kBusinessEntryConfigs] 中配置了录入，则显示「录入」FAB
/// 并提供长按编辑/删除主记录。
library;

import 'package:flutter/material.dart';

import '../core/business_entry_config.dart';
import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/generic_entry_service.dart';
import '../utils/search_filter.dart';
import 'detail_sheet.dart';
import 'generic_form_page.dart';
import 'generic_in_out_page.dart';
import 'theme.dart';

class BusinessListPage extends StatefulWidget {
  final TableDef table;
  final String? searchKey; // 搜索列 key，null 则不显示搜索框
  final Widget? header; // 可选顶部摘要区

  const BusinessListPage({
    super.key,
    required this.table,
    this.searchKey,
    this.header,
  });

  @override
  State<BusinessListPage> createState() => _BusinessListPageState();
}

class _BusinessListPageState extends State<BusinessListPage> {
  List<Map<String, Object?>> _rows = [];
  bool _loading = true;
  String _error = '';
  final _search = TextEditingController();
  String _kw = '';

  /// 当前表是否有录入配置（皮带/主模具/剪刀/上冲）。
  BusinessEntryConfig? get _config => entryConfigOf(widget.table);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final rows = await DbService.instance.queryAll(widget.table);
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
    return _rows
        .where((r) =>
            rowMatches(r, _kw, fields: widget.searchKey == null ? null : [widget.searchKey!]))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(title: Text(_appBarTitle)),
      body: Column(
        children: [
          if (widget.header != null) widget.header!,
          if (widget.searchKey != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                controller: _search,
                style: const TextStyle(color: kText),
                decoration: InputDecoration(
                  hintText: '搜索 ${_labelOf(widget.searchKey!)}',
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
      floatingActionButton: _config == null
          ? null
          : FloatingActionButton.extended(
              onPressed: _showEntryMenu,
              backgroundColor: kPrimary,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text('录入'),
            ),
    );
  }

  String get _appBarTitle =>
      _config == null ? widget.table.name : '${_config!.resourceName}列表';

  String _labelOf(String key) {
    for (final c in widget.table.columns) {
      if (c.key == key) return c.header;
    }
    return key;
  }

  /// 录入菜单：新增主记录 / 入库 / 使用。
  void _showEntryMenu() {
    final config = _config!;
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('${config.resourceName}录入',
                    style: const TextStyle(
                        color: kText,
                        fontSize: 16,
                        fontWeight: FontWeight.w600)),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.add_circle_outline, color: kPrimary),
              title: const Text('新增'),
              subtitle: Text('添加新的${config.resourceName}主记录'),
              onTap: () {
                Navigator.of(ctx).pop();
                _openForm(GenericFormPage(config: config));
              },
            ),
            ListTile(
              leading: const Icon(Icons.south_west, color: kPrimary),
              title: Text(config.inLabel),
              subtitle: const Text('记录到货入库'),
              onTap: () {
                Navigator.of(ctx).pop();
                _openForm(
                    GenericInOutPage(config: config, mode: InOutMode.in_));
              },
            ),
            ListTile(
              leading: const Icon(Icons.north_east, color: kWarn),
              title: Text(config.outLabel),
              subtitle: const Text('记录使用出库'),
              onTap: () {
                Navigator.of(ctx).pop();
                _openForm(
                    GenericInOutPage(config: config, mode: InOutMode.out));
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

  /// 长按卡片：编辑 / 删除。
  void _showCardMenu(Map<String, Object?> row) {
    final config = _config!;
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit, color: kPrimary),
              title: Text('编辑${config.resourceName}'),
              onTap: () {
                Navigator.of(ctx).pop();
                _edit(row);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: kDanger),
              title: Text('删除${config.resourceName}'),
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

  Future<void> _edit(Map<String, Object?> row) async {
    final changed = await Navigator.of(context).push(
      MaterialPageRoute(
          builder: (_) => GenericFormPage(config: _config!, existing: row)),
    );
    if (changed == true && mounted) _load();
  }

  Future<void> _delete(Map<String, Object?> row) async {
    final config = _config!;
    final name = '${row['name'] ?? ''}'.trim();
    final label = name.isEmpty ? '${row['id'] ?? ''}' : name;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除${config.resourceName}'),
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
      await GenericEntryService.instance.deleteInfo(config, '${row['id'] ?? ''}');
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
      return const Center(
          child: CircularProgressIndicator(color: kPrimary));
    }
    if (_error.isNotEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: kWarn, size: 40),
              const SizedBox(height: 12),
              Text(_error,
                  style: const TextStyle(color: kTextDim), textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (rows.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.inbox_outlined, color: kTextDim, size: 48),
            const SizedBox(height: 12),
            Text(_kw.isEmpty ? '暂无数据' : '无匹配结果',
                style: const TextStyle(color: kTextDim)),
            const SizedBox(height: 8),
            const Text('点击右上角同步按钮从坚果云拉取数据',
                style: TextStyle(color: kTextDim, fontSize: 12)),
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
          final row = rows[i];
          return _BusinessCard(
            title: _primaryText(row),
            fields: _fields(row),
            onTap: () => showDetailSheet(context, widget.table, row),
            onLongPress:
                _config == null ? null : () => _showCardMenu(row),
          );
        },
      ),
    );
  }

  List<(String, String)> _fields(Map<String, Object?> row) {
    final fields = <(String, String)>[];
    for (final c in widget.table.columns) {
      if (c.key == 'id' || c.key == 'name') continue;
      final v = row[c.key];
      if (v == null || '$v'.trim().isEmpty) continue;
      fields.add((c.header, '$v'));
      if (fields.length >= 4) break;
    }
    return fields;
  }

  String _primaryText(Map<String, Object?> row) {
    // 优先 name，其次 id，其次第一列
    if (row['name'] != null && '${row['name']}'.isNotEmpty) {
      return '${row['name']}';
    }
    if (row['id'] != null && '${row['id']}'.isNotEmpty) {
      return '#${row['id']}';
    }
    final first = widget.table.columns.first.key;
    return '${row[first] ?? ''}';
  }
}

/// 通用业务卡片：名称 + 字段摘要（与螺丝规格页卡片风格一致）。
class _BusinessCard extends StatelessWidget {
  final String title;
  final List<(String, String)> fields;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const _BusinessCard({
    required this.title,
    required this.fields,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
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
                    child: Text(title,
                        style: const TextStyle(
                            color: kText,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                  const Icon(Icons.chevron_right,
                      color: kTextDim, size: 22),
                ],
              ),
              if (fields.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Divider(color: kBorder, height: 1),
                ),
                _fieldGrid(fields),
              ],
            ],
          ),
        ),
      ),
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
    return RichText(
      text: TextSpan(
        children: [
          TextSpan(
              text: '$label ',
              style: const TextStyle(color: kTextDim, fontSize: 12.5)),
          TextSpan(
              text: value,
              style: const TextStyle(
                  color: kText, fontSize: 13, fontWeight: FontWeight.w500)),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
