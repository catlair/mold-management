/// 更多页：业务模块入口 + 云端同步 + 关于。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

/// 关于页版本号：由 build_apk.ps1 通过 --dart-define=APP_VERSION 注入
/// （对应 pubspec.yaml 的 version），避免硬编码导致显示旧版本。
const String kAppVersion = String.fromEnvironment('APP_VERSION', defaultValue: '');

class _MorePageState extends State<MorePage> {
  Map<String, int> _counts = {};
  bool _supabaseConfigured = false;

  @override
  void initState() {
    super.initState();
    _refresh();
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
                  leading: Icon(Icons.storage_outlined, color: kPrimary),
                  title: Text('Supabase 云端同步',
                      style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
                  subtitle: Text(
                    _supabaseConfigured ? '已配置云端真源' : '未配置，点此设置 Supabase 同步',
                    style: TextStyle(color: kTextDim, fontSize: 12),
                  ),
                  trailing: Icon(Icons.chevron_right,
                      color: kTextDim, size: 20),
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const SupabaseSettingsPage(),
                    ));
                    _refresh();
                  },
                ),
                _divider(),
                ListTile(
                  leading: Icon(Icons.dark_mode_outlined, color: kPrimary),
                  title: Text('外观主题',
                      style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
                  subtitle: Text(
                    _themeLabel(),
                    style: TextStyle(color: kTextDim, fontSize: 12),
                  ),
                  trailing: Icon(Icons.chevron_right,
                      color: kTextDim, size: 20),
                  onTap: _pickTheme,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _section('诊断'),
          Card(
            child: ListTile(
              leading: Icon(Icons.bug_report_outlined, color: kWarn),
              title: Text('查看错误日志',
                  style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
              subtitle: Text('同步失败等错误记录，可查看和复制',
                  style: TextStyle(color: kTextDim, fontSize: 12)),
              trailing:
                  Icon(Icons.chevron_right, color: kTextDim, size: 20),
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
                          style: TextStyle(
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
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('螺丝管理 · 移动版',
                      style: TextStyle(
                          color: kText,
                          fontSize: 15,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(kAppVersion.isEmpty ? '移动版' : 'v$kAppVersion · 移动版',
                      style: TextStyle(color: kTextDim, fontSize: 12.5)),
                  const SizedBox(height: 4),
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
          style: TextStyle(
              color: kText, fontSize: 14, fontWeight: FontWeight.w600)),
    );
  }

  String _themeLabel() {
    return switch (ThemeController.instance.mode) {
      ThemeMode.system => '跟随系统',
      ThemeMode.light => '浅色',
      _ => '深色',
    };
  }

  Future<void> _pickTheme() async {
    final current = ThemeController.instance.mode;
    final mode = await showModalBottomSheet<ThemeMode>(
      context: context,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('外观主题',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            _themeOption(ctx, ThemeMode.system, '跟随系统', current),
            _themeOption(ctx, ThemeMode.light, '浅色', current),
            _themeOption(ctx, ThemeMode.dark, '深色', current),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (mode != null) {
      await ThemeController.instance.setMode(mode);
      if (mounted) setState(() {});
    }
  }

  Widget _themeOption(
      BuildContext ctx, ThemeMode mode, String label, ThemeMode current) {
    final selected = current == mode;
    return ListTile(
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_off,
        color: selected ? kPrimary : kTextDim,
      ),
      title: Text(label, style: TextStyle(color: kText)),
      onTap: () => Navigator.pop(ctx, mode),
    );
  }

  Widget _divider() => const Divider(height: 1, indent: 52);

  Widget _moduleTile(String label, TableDef table, IconData icon) {
    final count = _counts[table.name] ?? 0;
    return ListTile(
      leading: Icon(icon, color: kPrimary),
      title: Text(label,
          style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
      subtitle: Text('共 $count 条', style: TextStyle(color: kTextDim, fontSize: 12)),
      trailing: Icon(Icons.chevron_right, color: kTextDim, size: 20),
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
