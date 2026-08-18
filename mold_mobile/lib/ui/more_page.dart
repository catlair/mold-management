/// 更多页：云端同步 + 外观主题 + 错误日志 + 关于。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/auth_service.dart';
import '../services/error_log.dart';
import '../services/pwa_install_service.dart';
import '../services/sync_service.dart';
import 'login_page.dart';
import '../main.dart' show HomeShell;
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
  bool _supabaseConfigured = false;
  bool _canInstallPwa = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    // PWA 安装状态（Web 端）：监听 beforeinstallprompt 变化刷新"安装"按钮显隐。
    _canInstallPwa = PwaInstallService.instance.canInstall;
    PwaInstallService.instance.changes.listen((v) {
      if (mounted) setState(() => _canInstallPwa = v);
    });
  }

  Future<void> _installPwa() async {
    final ok = await PwaInstallService.instance.promptInstall();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ok ? '已开始安装' : '已取消安装')),
    );
  }

  Future<void> _refresh() async {
    final s = await SyncService.instance.loadSupabaseCredential();
    if (!mounted) return;
    setState(() {
      // Web（PWA）端云端配置经构建注入（anon key），无需 shared_preferences 存储，视为已配置。
      _supabaseConfigured = s != null || AuthService.instance.isWeb;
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
          // PWA（Web 端）登录状态与退出登录入口
          if (AuthService.instance.isWeb) ...[
            _section('账号'),
            Card(
              child: ListTile(
                leading: Icon(Icons.account_circle_outlined, color: kPrimary),
                title: Text('当前账号',
                    style: TextStyle(
                        color: kText, fontWeight: FontWeight.w500)),
                subtitle: Text(
                  AuthService.instance.isLoggedIn
                      ? AuthService.instance.currentUserLabel
                      : '未登录',
                  style: TextStyle(color: kTextDim, fontSize: 12),
                ),
                trailing: AuthService.instance.isLoggedIn
                    ? TextButton(
                        onPressed: () async {
                          await AuthService.instance.logout();
                          if (!context.mounted) return;
                          // 返回登录页（重新鉴权）；登录成功后重建主界面
                          final nav = Navigator.of(context);
                          await nav.pushAndRemoveUntil(
                            MaterialPageRoute(
                              builder: (_) => LoginPage(
                                onLoginSuccess: () {
                                  nav.pushAndRemoveUntil(
                                    MaterialPageRoute(
                                      builder: (_) => const HomeShell(),
                                    ),
                                    (route) => false,
                                  );
                                },
                              ),
                            ),
                            (route) => false,
                          );
                        },
                        child: const Text('退出登录'),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 16),
          ],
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
                if (AuthService.instance.isWeb && _canInstallPwa)
                  ListTile(
                    leading: Icon(Icons.install_desktop_outlined, color: kPrimary),
                    title: Text('安装到桌面',
                        style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
                    subtitle: Text('把 PWA 装到桌面或应用列表，离线可启动',
                        style: TextStyle(color: kTextDim, fontSize: 12)),
                    trailing: Icon(Icons.chevron_right, color: kTextDim, size: 20),
                    onTap: _installPwa,
                  ),
                if (AuthService.instance.isWeb && _canInstallPwa)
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
}
