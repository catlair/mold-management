/// 通用业务列表页：显示某张表的数据（支持搜索 + 详情弹层）。
library;

import 'package:flutter/material.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import 'detail_sheet.dart';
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

  @override
  void initState() {
    super.initState();
    _load();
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
    if (_kw.isEmpty || widget.searchKey == null) return _rows;
    final key = widget.searchKey!;
    return _rows.where((r) {
      final v = r[key]?.toString() ?? '';
      return v.contains(_kw);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(title: Text(widget.table.name)),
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
    );
  }

  String _labelOf(String key) {
    for (final c in widget.table.columns) {
      if (c.key == key) return c.header;
    }
    return key;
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
  const _BusinessCard({
    required this.title,
    required this.fields,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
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
