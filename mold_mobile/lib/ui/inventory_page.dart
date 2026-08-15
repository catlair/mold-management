/// 库存页：冲头/牙板/皮带/主模具/剪刀/上冲 六张库存汇总表切换浏览。
library;

import 'package:flutter/material.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../utils/search_filter.dart';
import 'detail_sheet.dart';
import 'theme.dart';

class InventoryPage extends StatefulWidget {
  const InventoryPage({super.key});

  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  final List<TableDef> _tables = [
    Tables.punchStock,
    Tables.dieStock,
    Tables.beltStock,
    Tables.mainMoldStock,
    Tables.scissorStock,
    Tables.upperPunchStock,
  ];
  int _tab = 0;
  List<Map<String, Object?>> _rows = [];
  bool _loading = true;
  String _error = '';
  String _kw = '';
  final _search = TextEditingController();

  TableDef get _table => _tables[_tab];

  List<Map<String, Object?>> get _filtered {
    if (_kw.isEmpty) return _rows;
    return _rows
        .where((r) => rowMatches(
              r,
              _kw,
              fields: ['name', 'currentStock', 'safetyStock', 'status'],
            ))
        .toList();
  }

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
      final rows = await DbService.instance.queryAll(_table);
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

  void _switch(int i) {
    if (i == _tab) return;
    _search.clear();
    setState(() {
      _tab = i;
      _kw = '';
      _rows = [];
      _loading = true;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(title: const Text('库存')),
      body: Column(
        children: [
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              itemCount: _tables.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final selected = i == _tab;
                final name = _tables[i].name.replaceAll('库存汇总', '');
                return ChoiceChip(
                  label: Text(name),
                  selected: selected,
                  showCheckmark: false,
                  onSelected: (_) => _switch(i),
                  selectedColor: kPrimary.withValues(alpha: 0.25),
                  backgroundColor: kCard,
                  side: BorderSide(
                    color: selected ? kPrimary : kBorder,
                  ),
                  labelStyle: TextStyle(
                    color: selected ? kPrimary : kTextDim,
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            child: TextField(
              controller: _search,
              style: const TextStyle(color: kText),
              decoration: InputDecoration(
                hintText: '搜索名称 / 库存数量 / 状态',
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
          Expanded(child: _body(_filtered)),
        ],
      ),
    );
  }

  Widget _body(List<Map<String, Object?>> rows) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: kPrimary));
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
                  style: const TextStyle(color: kTextDim),
                  textAlign: TextAlign.center),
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
          return _StockCard(row: r, table: _table, onTap: () {
            showDetailSheet(context, _table, r);
          });
        },
      ),
    );
  }
}

/// 库存卡片：名称 + 当前库存（突出）+ 安全库存/状态标签。
class _StockCard extends StatelessWidget {
  final Map<String, Object?> row;
  final TableDef table;
  final VoidCallback onTap;
  const _StockCard({
    required this.row,
    required this.table,
    required this.onTap,
  });

  String _s(String key) => '${row[key] ?? ''}'.trim();

  @override
  Widget build(BuildContext context) {
    final name = _s('name');
    final id = _s(table.columns.first.key);
    final displayName = name.isEmpty ? '#$id' : name;
    final stock = _s('currentStock');
    final safety = _s('safetyStock');
    final status = _s('status');
    final low = status.isEmpty &&
        stock.isNotEmpty &&
        safety.isNotEmpty &&
        double.tryParse(stock) != null &&
        double.tryParse(safety) != null &&
        double.parse(stock) < double.parse(safety);

    final isLow = status.isNotEmpty && (status.contains('缺') || status.contains('低'));
    final stockColor = isLow || low ? kWarn : kOk;
    final statusText = isLow ? '库存偏低' : (low ? '低于安全值' : '');

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              // 库存数量徽章
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: stockColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: stockColor.withValues(alpha: 0.3)),
                ),
                alignment: Alignment.center,
                child: Text(
                  stock.isEmpty ? '—' : stock,
                  style: TextStyle(
                    color: stockColor,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      style: const TextStyle(
                          color: kText,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (safety.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('安全库存：$safety',
                          style: const TextStyle(
                              color: kTextDim, fontSize: 12.5)),
                    ],
                    if (statusText.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      _statusChip(statusText, stockColor),
                    ],
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: kTextDim, size: 22),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusChip(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(text,
          style: TextStyle(
              color: color, fontSize: 11.5, fontWeight: FontWeight.w600)),
    );
  }
}
