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
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: rows.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, i) {
          final row = rows[i];
          return ListTile(
            onTap: () => showDetailSheet(context, widget.table, row),
            title: Text(
              _primaryText(row),
              style: const TextStyle(
                  color: kText, fontWeight: FontWeight.w500, fontSize: 15),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              _subtitle(row),
              style: const TextStyle(color: kTextDim, fontSize: 12.5),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right, color: kTextDim, size: 20),
          );
        },
      ),
    );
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

  String _subtitle(Map<String, Object?> row) {
    final parts = <String>[];
    for (final c in widget.table.columns) {
      if (c.key == 'id' || c.key == 'name') continue;
      final v = row[c.key];
      if (v == null || '$v'.trim().isEmpty) continue;
      parts.add('${c.header}: $v');
      if (parts.length >= 3) break;
    }
    return parts.join('  ·  ');
  }
}
