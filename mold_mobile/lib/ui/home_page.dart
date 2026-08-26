/// 首页：数据概览 + 同步入口。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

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
  bool _syncing = false; // 手动同步进行中
  bool _autoSyncing = false; // 启动后自动同步进行中
  String _syncMsg = '';
  DateTime? _lastSync;
  String? _syncError;

  /// 是否正在「从云端加载数据」（手动或自动任一进行中）。
  /// 用于同步卡片的转圈动画与提示文案，避免自动同步期间静止、
  /// 误导用户以为需要手动点击。
  bool get _busy => _syncing || _autoSyncing;
  /// 当前加载提示文案（自动同步优先显示其阶段，否则用已缓存的 _syncMsg）。
  String get _busyMsg =>
      _autoSyncing ? _autoSyncMsg : (_syncing ? _syncMsg : '');

  String _autoSyncMsg = '正在从云端加载数据…';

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
  /// 同步期间通过 _autoSyncing 驱动卡片转圈 + 「正在从云端加载数据…」提示。
  Future<void> _autoSync() async {
    if (_autoSyncing) return;
    _autoSyncing = true;
    setState(() => _autoSyncMsg = '正在从云端加载数据…');
    try {
      await SyncService.instance.syncFromSupabase(
        onProgress: (stage) {
          if (!mounted) return;
          // 自动同步也实时显示云端阶段（如「增量拉取云端变更…」），但首尾保持加载语义。
          setState(() => _autoSyncMsg = stage.startsWith('完成')
              ? '正在更新本地数据…'
              : '正在从云端加载数据…（$stage）');
        },
      );
      if (!mounted) return;
      setState(() => _syncError = null);
      await _refresh();
    } catch (e) {
      // 静默：自动同步失败不打扰，保留本地数据供离线浏览。
      await ErrorLog.instance.write('sync', e);
    } finally {
      _autoSyncing = false;
      if (mounted) setState(() {});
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
    TDToast.showText(msg, context: context);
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
            style: TextStyle(color: kText, fontSize: 13.5),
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
      // 首页无返回语义，关闭默认返回箭头。
      appBar: TDNavBar(
        title: '模具管理',
        backgroundColor: kSurface,
        titleColor: kText,
        useDefaultBack: false,
      ),
      body: RefreshIndicator(
        color: kPrimary,
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
          children: [
            _syncCard(),
            const SizedBox(height: 14),
            _sectionTitle('业务模块'),
            const SizedBox(height: 8),
            _moduleCards(),
          ],
        ),
      ),
    );
  }

  Widget _syncCard() {
    final has = DbService.instance.hasDatabase;
    final busy = _busy;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kBorder),
      ),
      child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: kPrimary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              // 手动或自动同步进行中均显示转圈动画，明确告知「正在加载」。
              child: busy
                  ? Padding(
                      padding: const EdgeInsets.all(12),
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: kPrimary),
                    )
                  : Icon(Icons.cloud_sync, color: kPrimary, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    // 加载中显示实时阶段文案；否则显示数据状态/同步结果。
                    busy
                        ? _busyMsg
                        : _syncError != null
                            ? '同步失败'
                            : _statusLine(has),
                    style: TextStyle(
                        color: kText, fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _syncError != null
                        ? _syncError!
                        : busy
                            // 加载期间明确提示：系统正在自动加载，无需手动点击。
                            ? '正在自动从云端加载数据，请稍候…'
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
            // 加载中禁用按钮（转圈代替），避免重复触发。
            TDButton(
              text: '同步',
              type: TDButtonType.fill,
              theme: TDButtonTheme.primary,
              size: TDButtonSize.medium,
              disabled: busy,
              iconWidget: const Icon(Icons.download, size: 18),
              onTap: _sync,
            ),
        ],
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
      style: TextStyle(
          color: kText, fontSize: 14, fontWeight: FontWeight.w600),
    );
  }

  /// 统一的业务模块入口：只出现一次，卡片网格风格（与列表页卡片一致）。
  static const _modules = [
    (Tables.screwSpec, Icons.settings_suggest, '螺丝规格'),
    (Tables.punchInfo, Icons.gesture, '冲头信息'),
    (Tables.dieInfo, Icons.grid_on, '牙板信息'),
    (Tables.beltInfo, Icons.linear_scale, '皮带信息'),
    (Tables.mainMoldInfo, Icons.precision_manufacturing, '主模具信息'),
    (Tables.scissorInfo, Icons.content_cut, '剪刀信息'),
    (Tables.upperPunchInfo, Icons.vertical_align_top, '上冲信息'),
  ];

  Widget _moduleCards() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final crossAxisCount = width > 600 ? 2 : 1;
        const spacing = 12.0;
        final itemWidth =
            (width - (crossAxisCount - 1) * spacing) / crossAxisCount;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: _modules.map((e) {
            final (table, icon, label) = e;
            final count = _counts[table.name] ?? 0;
            return SizedBox(
              width: itemWidth,
              child: _ModuleCard(
                icon: icon,
                label: label,
                count: count,
                onTap: () => _openModule(table),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  void _openModule(TableDef table) {
    // 螺丝/牙板/冲头有底部 Tab 专用页（UI 更完整），其余走通用列表页。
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
      builder: (_) => BusinessListPage(table: table, searchKey: 'name'),
    ));
  }
}

/// 模块入口卡片：风格与螺丝规格等列表页卡片保持一致。
class _ModuleCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final int count;
  final VoidCallback onTap;

  const _ModuleCard({
    required this.icon,
    required this.label,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kBorder),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: kPrimary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: kPrimary, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label,
                        style: TextStyle(
                            color: kText,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text('共 $count 条记录',
                        style: TextStyle(color: kTextDim, fontSize: 12)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: kTextDim, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}
