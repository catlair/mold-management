/// 库存页：冲头/牙板/皮带/主模具/剪刀/上冲 六张库存汇总表切换浏览。
library;

import 'package:flutter/material.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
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

  TableDef get _table => _tables[_tab];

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
    setState(() {
      _tab = i;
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
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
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
    if (_rows.isEmpty) {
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
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: _rows.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, i) {
          final r = _rows[i];
          return _StockTile(row: r, table: _table, onTap: () {
            showDetailSheet(context, _table, r);
          });
        },
      ),
    );
  }
}

class _StockTile extends StatelessWidget {
  final Map<String, Object?> row;
  final TableDef table;
  final VoidCallback onTap;
  const _StockTile({
    required this.row,
    required this.table,
    required this.onTap,
  });

  String _s(String key) => '${row[key] ?? ''}'.trim();

  @override
  Widget build(BuildContext context) {
    final name = _s('name');
    final stock = _s('currentStock');
    final safety = _s('safetyStock');
    final status = _s('status');
    final low = status.isEmpty &&
        stock.isNotEmpty &&
        safety.isNotEmpty &&
        double.tryParse(stock) != null &&
        double.tryParse(safety) != null &&
        double.parse(stock) < double.parse(safety);

    final Color stockColor;
    if (status.isNotEmpty && (status.contains('缺') || status.contains('低'))) {
      stockColor = kWarn;
    } else if (low) {
      stockColor = kWarn;
    } else {
      stockColor = kOk;
    }

    return ListTile(
      onTap: onTap,
      title: Text(
        name.isEmpty ? '#${_s(table.columns.first.key)}' : name,
        style: const TextStyle(
            color: kText, fontWeight: FontWeight.w500, fontSize: 15),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          safety.isEmpty ? '安全库存：—' : '安全库存：$safety',
          style: const TextStyle(color: kTextDim, fontSize: 12),
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            stock.isEmpty ? '—' : stock,
            style: TextStyle(
              color: stockColor,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 10),
          const Icon(Icons.chevron_right, color: kTextDim, size: 20),
        ],
      ),
    );
  }
}
