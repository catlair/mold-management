/// 首页：数据概览 + 同步入口。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/error_log.dart';
import '../services/supabase_config.dart';
import '../services/sync_service.dart';
import 'business_list_page.dart';
import 'theme.dart';

class HomePage extends StatefulWidget {
  /// 底部 Tab 切换回调（首页概览点击螺丝/牙板时切换到对应 Tab，避免重复页面）。
  final ValueChanged<int>? onSwitchTab;
  const HomePage({super.key, this.onSwitchTab});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Map<String, int> _counts = {};
  bool _syncing = false;
  bool _autoSyncing = false;
  String _syncMsg = '';
  DateTime? _lastSync;
  String? _syncError;

  @override
  void initState() {
    super.initState();
    _refresh();
    // 自动同步：内置了云端配置时，启动后自动从云端拉取数据，无需手动点击。
    if (supabaseConfigured) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _autoSync());
    }
    // 云端同步完成后刷新本页计数。
    SyncService.instance.addListener(_onSync);
  }

  @override
  void dispose() {
    SyncService.instance.removeListener(_onSync);
    super.dispose();
  }

  void _onSync() {
    if (mounted) _refresh();
  }

  Future<void> _refresh() async {
    final has = DbService.instance.hasDatabase;
    if (has) {
      try {
        final counts = await DbService.instance.overviewCounts();
        if (!mounted) return;
        setState(() => _counts = counts);
      } catch (e) {
        if (!mounted) return;
        setState(() => _syncError = '读取数据失败: $e');
      }
    }
    final last = await SyncService.instance.lastSyncAt();
    if (!mounted) return;
    setState(() => _lastSync = last);
  }

  /// 启动后自动同步：每次启动都在后台静默从云端拉取最新数据，
  /// 不阻塞 UI，不弹错误弹窗；同步完成由 SyncService 通知各页面刷新。
  Future<void> _autoSync() async {
    if (_autoSyncing) return;
    _autoSyncing = true;
    try {
      await SyncService.instance.syncFromSupabase();
      if (!mounted) return;
      setState(() => _syncError = null);
      await _refresh();
    } catch (e) {
      // 静默：自动同步失败不打扰，保留本地数据供离线浏览。
      await ErrorLog.instance.write('sync', e);
    } finally {
      _autoSyncing = false;
    }
  }

  Future<void> _sync() async {
    if (_syncing) return;
    if (!supabaseConfigured) {
      _toast('未内置云端配置：请使用 build_apk.ps1 注入 SUPABASE_URL / SUPABASE_KEY 后打包');
      return;
    }
    setState(() {
      _syncing = true;
      _syncMsg = '连接云端…';
      _syncError = null;
    });
    try {
      await SyncService.instance.syncFromSupabase(
        onProgress: (stage) {
          if (!mounted) return;
          setState(() => _syncMsg = stage);
        },
      );
      final now = DateTime.now();
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _syncMsg = '同步完成';
        _lastSync = now;
      });
      await _refresh();
      _toast('同步成功：${_fmtTime(now)}');
    } catch (e) {
      await ErrorLog.instance.write('sync', e);
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _syncError = '$e';
      });
      _showErrorDialog('同步失败', e);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  /// 可复制的错误对话框（手机弹窗文本无法复制的问题）。
  void _showErrorDialog(String title, Object error) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: SelectableText(
            '$error',
            style: const TextStyle(color: kText, fontSize: 13.5),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              // 复制错误文本到剪贴板
              Clipboard.setData(ClipboardData(text: '$error'));
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(content: Text('错误内容已复制，可直接粘贴发送')),
              );
            },
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('复制错误'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  String _fmtTime(DateTime t) {
    final local = t.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(title: const Text('模具管理')),
      body: RefreshIndicator(
        color: kPrimary,
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
          children: [
            _syncCard(),
            const SizedBox(height: 14),
            _sectionTitle('数据概览'),
            const SizedBox(height: 8),
            _overviewGrid(),
            const SizedBox(height: 14),
            _sectionTitle('业务模块'),
            const SizedBox(height: 8),
            _moduleList(),
          ],
        ),
      ),
    );
  }

  Widget _syncCard() {
    final has = DbService.instance.hasDatabase;
    final syncing = _syncing;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: kPrimary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: syncing
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: kPrimary),
                    )
                  : const Icon(Icons.cloud_sync, color: kPrimary, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    syncing ? _syncMsg : _statusLine(has),
                    style: const TextStyle(
                        color: kText, fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _syncError != null
                        ? _syncError!
                        : _lastSync == null
                            ? '尚未同步，点击右侧按钮拉取数据'
                            : '上次同步：${_fmtTime(_lastSync!)}',
                    style: TextStyle(
                      color: _syncError != null ? kWarn : kTextDim,
                      fontSize: 12,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: syncing ? null : _sync,
              style: FilledButton.styleFrom(
                backgroundColor: kPrimary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
              icon: const Icon(Icons.download, size: 18),
              label: const Text('同步'),
            ),
          ],
        ),
      ),
    );
  }

  String _statusLine(bool has) {
    if (!has) return '本地暂无数据';
    final total = _counts.values.fold<int>(0, (a, b) => a + b);
    return '数据就绪 · 共 $total 条记录';
  }

  Widget _sectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
          color: kText, fontSize: 14, fontWeight: FontWeight.w600),
    );
  }

  Widget _overviewGrid() {
    final entries = [
      (Tables.screwSpec.name, Icons.settings_suggest),
      (Tables.punchInfo.name, Icons.gesture),
      (Tables.dieInfo.name, Icons.grid_on),
      (Tables.beltInfo.name, Icons.linear_scale),
      (Tables.mainMoldInfo.name, Icons.precision_manufacturing),
      (Tables.scissorInfo.name, Icons.content_cut),
      (Tables.upperPunchInfo.name, Icons.vertical_align_top),
    ];
    return GridView.count(
      crossAxisCount: 4,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 0.92,
      children: entries.map((e) {
        final name = e.$1;
        final count = _counts[name] ?? 0;
        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            final table = _tableByName(name);
            // 底部 Tab 已有独立页面（螺丝=1、牙板=2、冲头=3）：直接切换，避免重复页面
            if (table == Tables.screwSpec && widget.onSwitchTab != null) {
              widget.onSwitchTab!(1);
              return;
            }
            if (table == Tables.dieInfo && widget.onSwitchTab != null) {
              widget.onSwitchTab!(2);
              return;
            }
            if (table == Tables.punchInfo && widget.onSwitchTab != null) {
              widget.onSwitchTab!(3);
              return;
            }
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => BusinessListPage(table: table),
            ));
          },
          child: Container(
            decoration: BoxDecoration(
              color: kCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: kBorder),
            ),
            padding: const EdgeInsets.all(8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(e.$2, color: kPrimary, size: 22),
                const SizedBox(height: 6),
                Text('$count',
                    style: const TextStyle(
                        color: kText,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(_shortName(name),
                    style: const TextStyle(color: kTextDim, fontSize: 10.5),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  String _shortName(String tableName) {
    if (tableName == '螺丝规格表') return '螺丝';
    if (tableName == '冲头信息表') return '冲头';
    if (tableName == '牙板信息表') return '牙板';
    if (tableName == '皮带信息表') return '皮带';
    if (tableName == '主模具信息表') return '主模具';
    if (tableName == '剪刀信息表') return '剪刀';
    if (tableName == '上冲信息表') return '上冲';
    return tableName;
  }

  TableDef _tableByName(String name) {
    for (final t in [
      Tables.screwSpec,
      Tables.punchInfo,
      Tables.dieInfo,
      Tables.beltInfo,
      Tables.mainMoldInfo,
      Tables.scissorInfo,
      Tables.upperPunchInfo,
    ]) {
      if (t.name == name) return t;
    }
    return Tables.screwSpec;
  }

  Widget _moduleList() {
    // 螺丝/牙板/冲头走专用页（shell 中），这里列其余模块
    final items = [
      ('皮带管理', Tables.beltInfo, Icons.linear_scale),
      ('主模具管理', Tables.mainMoldInfo, Icons.precision_manufacturing),
      ('剪刀管理', Tables.scissorInfo, Icons.content_cut),
      ('上冲管理', Tables.upperPunchInfo, Icons.vertical_align_top),
    ];
    return Card(
      child: Column(
        children: items
            .map((e) => ListTile(
                  leading: Icon(e.$3, color: kPrimary),
                  title: Text(e.$2.name,
                      style: const TextStyle(
                          color: kText, fontWeight: FontWeight.w500)),
                  subtitle: Text('共 ${_counts[e.$2.name] ?? 0} 条',
                      style: const TextStyle(color: kTextDim, fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right,
                      color: kTextDim, size: 20),
                  onTap: () {
                    Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => BusinessListPage(
                        table: e.$2,
                        searchKey: 'name',
                      ),
                    ));
                  },
                ))
            .toList(),
      ),
    );
  }
}
