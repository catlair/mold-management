/// 更多页：业务模块入口 + 云端同步 + 关于。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/constants.dart';
import '../data/db_service.dart';
import '../services/error_log.dart';
import '../services/sync_service.dart';
import 'business_list_page.dart';
import 'punch_page.dart';
import 'supabase_settings_page.dart';
import 'theme.dart';

class MorePage extends StatefulWidget {
  const MorePage({super.key});

  @override
  State<MorePage> createState() => _MorePageState();
}

class _MorePageState extends State<MorePage> {
  Map<String, int> _counts = {};
  bool _supabaseConfigured = false;
  String _appVersion = '';

  @override
  void initState() {
    super.initState();
    _refresh();
    _loadVersion();
  }

  /// 读取真实版本号（pubspec version，避免关于页显示旧版本）。
  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _appVersion = 'v${info.version} · 移动版');
    } catch (_) {
      if (!mounted) return;
      setState(() => _appVersion = '移动版');
    }
  }

  Future<void> _refresh() async {
    final s = await SyncService.instance.loadSupabaseCredential();
    Map<String, int> counts = {};
    if (DbService.instance.hasDatabase) {
      try {
        counts = await DbService.instance.overviewCounts();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _counts = counts;
      _supabaseConfigured = s != null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(title: const Text('更多')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
        children: [
          _section('业务模块'),
          Card(
            child: Column(
              children: [
                _moduleTile('冲头管理', Tables.punchInfo, Icons.gesture),
                _divider(),
                _moduleTile('皮带管理', Tables.beltInfo, Icons.linear_scale),
                _divider(),
                _moduleTile(
                    '主模具管理', Tables.mainMoldInfo, Icons.precision_manufacturing),
                _divider(),
                _moduleTile('剪刀管理', Tables.scissorInfo, Icons.content_cut),
                _divider(),
                _moduleTile('上冲管理', Tables.upperPunchInfo, Icons.vertical_align_top),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _section('设置'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.storage_outlined, color: kPrimary),
                  title: const Text('Supabase 云端同步',
                      style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
                  subtitle: Text(
                    _supabaseConfigured ? '已配置云端真源' : '未配置，点此设置 Supabase 同步',
                    style: const TextStyle(color: kTextDim, fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right,
                      color: kTextDim, size: 20),
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const SupabaseSettingsPage(),
                    ));
                    _refresh();
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _section('诊断'),
          Card(
            child: ListTile(
              leading: const Icon(Icons.bug_report_outlined, color: kWarn),
              title: const Text('查看错误日志',
                  style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
              subtitle: const Text('同步失败等错误记录，可查看和复制',
                  style: TextStyle(color: kTextDim, fontSize: 12)),
              trailing:
                  const Icon(Icons.chevron_right, color: kTextDim, size: 20),
              onTap: () async {
                final content = await ErrorLog.instance.readAll();
                if (!context.mounted) return;
                showDialog(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('错误日志'),
                    content: SizedBox(
                      width: double.maxFinite,
                      child: SingleChildScrollView(
                        child: SelectableText(
                          content,
                          style: const TextStyle(
                              color: kText, fontSize: 12.5, height: 1.4),
                        ),
                      ),
                    ),
                    actions: [
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: content));
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(content: Text('日志已复制')),
                          );
                        },
                        icon: const Icon(Icons.copy, size: 16),
                        label: const Text('复制日志'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          _section('关于'),
          Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('螺丝管理 · 移动版',
                      style: TextStyle(
                          color: kText,
                          fontSize: 15,
                          fontWeight: FontWeight.w600)),
                  SizedBox(height: 4),
                  Text(_appVersion.isEmpty ? '移动版' : _appVersion,
                      style: TextStyle(color: kTextDim, fontSize: 12.5)),
                  SizedBox(height: 4),
                  Text('支持螺丝规格、牙板、冲头、皮带等业务数据的浏览与录入，'
                      '库存实时计算，与桌面版通过云端同步互通。',
                      style: TextStyle(color: kTextDim, fontSize: 12.5, height: 1.5)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
      child: Text(title,
          style: const TextStyle(
              color: kText, fontSize: 14, fontWeight: FontWeight.w600)),
    );
  }

  Widget _divider() => const Divider(height: 1, indent: 52);

  Widget _moduleTile(String label, TableDef table, IconData icon) {
    final count = _counts[table.name] ?? 0;
    return ListTile(
      leading: Icon(icon, color: kPrimary),
      title: Text(label,
          style: const TextStyle(color: kText, fontWeight: FontWeight.w500)),
      subtitle: Text('共 $count 条', style: const TextStyle(color: kTextDim, fontSize: 12)),
      trailing: const Icon(Icons.chevron_right, color: kTextDim, size: 20),
      onTap: () {
        // 冲头有专用页面（含录入）；其余走通用列表页（皮带/主模具/剪刀/上冲含录入）
        final page = table.name == '冲头信息表'
            ? const PunchPage()
            : BusinessListPage(table: table, searchKey: 'name');
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => page));
      },
    );
  }
}
