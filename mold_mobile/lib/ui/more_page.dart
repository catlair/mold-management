/// 更多页：云端同步 + 外观主题 + 错误日志 + 关于。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:url_launcher/url_launcher.dart';

import '../services/auth_service.dart';
import '../services/error_log.dart';
import '../services/pwa_install_service.dart';
import '../services/supabase_config.dart';
import '../services/sync_service.dart';
import '../services/update_check_service.dart'
    show
        fetchApkDownload,
        ApkDownloadInfo,
        fetchExeDownload,
        ExeDownloadInfo,
        fetchLatestUpdate,
        compareVersions;
import 'login_page.dart';
import '../main.dart' show HomeShell;
import 'supabase_settings_page.dart';
import 'tdesign_demo_page.dart';
import 'theme.dart';
import 'font_size.dart';
import '../services/page_refresh_service.dart';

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
  bool _checkingUpdate = false;
  ApkDownloadInfo? _apkDownload;
  bool _loadingApk = false;
  ExeDownloadInfo? _exeDownload;
  bool _loadingExe = false;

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
    // 全平台（APK/PWA）云端配置经构建注入（anon key + 员工登录），视为已配置。
    setState(() {
      _supabaseConfigured = supabaseConfigured;
    });
    // 登录后拉取移动端最新 APK 下载信息（「获取安装包」入口）。
    if (AuthService.instance.isLoggedIn) {
      _loadApkDownload();
      if (kIsWeb) _loadExeDownload();
    }
  }

  /// 拉取移动端最新 APK 下载直链（登录后）。失败静默（入口隐藏）。
  Future<void> _loadApkDownload() async {
    if (_loadingApk) return;
    setState(() => _loadingApk = true);
    final info = await fetchApkDownload();
    if (!mounted) return;
    setState(() {
      _apkDownload = info;
      _loadingApk = false;
    });
  }

  Future<void> _loadExeDownload() async {
    if (_loadingExe) return;
    setState(() => _loadingExe = true);
    final info = await fetchExeDownload();
    if (!mounted) return;
    setState(() {
      _exeDownload = info;
      _loadingExe = false;
    });
  }

  /// 手动检查更新（APK）：拉取最新清单，比对版本；有新版弹窗提供下载。
  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    final info = await fetchLatestUpdate();
    if (!mounted) return;
    setState(() => _checkingUpdate = false);

    // 未注入版本号：无法确认当前版本，提示去下载页。
    if (kAppVersion.isEmpty) {
      _showUpdateError('无法确认当前版本，请前往下载页安装最新版');
      return;
    }
    // 无更新清单 / 网络失败。
    if (info == null) {
      _showUpdateError('检查失败，请稍后重试');
      return;
    }
    // 已是最新。
    if (compareVersions(info.version, kAppVersion) <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('已是最新版本'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    // 有新版：弹窗展示版本 + 说明 + 去下载。
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('发现新版本 v${info.version}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (info.notes.isNotEmpty) ...[
              Text(info.notes, style: const TextStyle(fontSize: 13, height: 1.6)),
              const SizedBox(height: 8),
            ],
            Text('当前版本 v$kAppVersion，点击「去下载」打开下载页安装。',
                style: TextStyle(color: kTextDim, fontSize: 12.5)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await _openExternal(info.apkUrl);
            },
            child: const Text('去下载'),
          ),
        ],
      ),
    );
  }

  void _showUpdateError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(title: const Text('更多')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
        children: [
          // APK/PWA 全平台登录状态与退出登录入口
          _section('账号'),
          Card(
            child: ListTile(
              leading: Icon(Icons.account_circle_outlined, color: kPrimary),
              title: Text('当前账号',
                  style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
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
                _divider(),
                ListTile(
                  leading: Icon(Icons.format_size_outlined, color: kPrimary),
                  title: Text('字体大小',
                      style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
                  subtitle: Text(
                    '大字模式：${FontSizeController.instance.tier.label}（${_fontSizeDesc()}）',
                    style: TextStyle(color: kTextDim, fontSize: 12),
                  ),
                  trailing: Icon(Icons.chevron_right,
                      color: kTextDim, size: 20),
                  onTap: _pickFontSize,
                ),
                _divider(),
                ListTile(
                  leading: Icon(Icons.refresh_rounded, color: kPrimary),
                  title: Text('强制刷新数据',
                      style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
                  subtitle: Text(
                    '清空本地并从云端重新加载全部数据',
                    style: TextStyle(color: kTextDim, fontSize: 12),
                  ),
                  trailing: Icon(Icons.chevron_right,
                      color: kTextDim, size: 20),
                  onTap: _forceRefresh,
                ),
                _divider(),
                ListTile(
                  leading: Icon(Icons.restart_alt, color: kPrimary),
                  title: Text('强制刷新页面',
                      style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
                  subtitle: Text(
                    '清空浏览器缓存并重新加载前端（修复界面未更新）',
                    style: TextStyle(color: kTextDim, fontSize: 12),
                  ),
                  trailing: Icon(Icons.chevron_right,
                      color: kTextDim, size: 20),
                  onTap: () {
                    // Web 端整页 reload 绕开 HTTP 缓存；原生端软重绘。
                    forceRefreshPage();
                  },
                ),
                _divider(),
                // UI 试水：TDesign Flutter 组件演示页（分支 feat/mobile-tdesign-ui，评估后可移除）
                ListTile(
                  leading: Icon(Icons.style_outlined, color: kSecondary),
                  title: Text('TDesign 组件试水',
                      style: TextStyle(color: kText, fontWeight: FontWeight.w500)),
                  subtitle: Text(
                    '新 UI 库观感评估（螺丝规格示例页）',
                    style: TextStyle(color: kTextDim, fontSize: 12),
                  ),
                  trailing: Icon(Icons.chevron_right,
                      color: kTextDim, size: 20),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const TDesignDemoPage()),
                    );
                  },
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
          // 获取安装包：登录后展示移动端 APK 下载入口（保留原「检查更新」不动）。
          if (AuthService.instance.isLoggedIn) ...[
            _section('获取安装包'),
            Card(
              child: Column(
                children: [
                  if (kIsWeb) ...[
                    ListTile(
                      leading: Icon(Icons.computer_outlined, color: kPrimary),
                      title: Text('桌面端安装包',
                          style:
                              TextStyle(color: kText, fontWeight: FontWeight.w500)),
                      subtitle: _exeDownload == null
                          ? Text(
                              _loadingExe ? '正在获取最新版本…' : '暂无可下载的安装包',
                              style: TextStyle(color: kTextDim, fontSize: 12))
                          : Text(
                              '最新 v${_exeDownload!.version} · 点击下载 Windows 客户端',
                              style: TextStyle(color: kTextDim, fontSize: 12)),
                      trailing: _exeDownload == null
                          ? null
                          : Icon(Icons.download_rounded, color: kPrimary, size: 20),
                      onTap: _exeDownload == null
                          ? null
                          : () async {
                              await _openExternal(_exeDownload!.exeUrl);
                            },
                    ),
                    _divider(),
                  ],
                  ListTile(
                    leading: Icon(Icons.android_outlined, color: kPrimary),
                    title: Text('移动端安装包',
                        style:
                            TextStyle(color: kText, fontWeight: FontWeight.w500)),
                    subtitle: _apkDownload == null
                        ? Text(
                            _loadingApk ? '正在获取最新版本…' : '暂无可下载的安装包',
                            style: TextStyle(color: kTextDim, fontSize: 12))
                        : Text(
                            '最新 v${_apkDownload!.version} · 点击下载 APK',
                            style: TextStyle(color: kTextDim, fontSize: 12)),
                    trailing: _apkDownload == null
                        ? null
                        : Icon(Icons.download_rounded, color: kPrimary, size: 20),
                    onTap: _apkDownload == null
                        ? null
                        : () async {
                            await _openExternal(_apkDownload!.apkUrl);
                          },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          _section('关于'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('螺丝管理',
                      style: TextStyle(
                          color: kText,
                          fontSize: 15,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(kAppVersion.isEmpty
                      ? (kIsWeb ? 'Web 版' : '移动版')
                      : 'v$kAppVersion · ${kIsWeb ? 'Web 版' : '移动版'}',
                      style: TextStyle(color: kTextDim, fontSize: 12.5)),
                  const SizedBox(height: 4),
                  Text('支持螺丝规格、牙板、冲头、皮带等业务数据的浏览与录入，'
                      '库存实时计算，与桌面版通过云端同步互通。',
                      style: TextStyle(color: kTextDim, fontSize: 12.5, height: 1.5)),
                  // APK 检查更新入口（PWA 由 Service Worker 缓存破冰自动更新，无需手动）。
                  if (!kIsWeb) ...[
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _checkingUpdate ? null : () => _checkUpdate(),
                      icon: _checkingUpdate
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.system_update_alt, size: 18),
                      label: Text(_checkingUpdate ? '正在检查…' : '检查更新'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        minimumSize: const Size(0, 34),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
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

  String _fontSizeDesc() {
    final f = FontSizeController.instance.factor;
    if (f <= 1.0) return '界面默认大小';
    return '放大到约 ${(f * 100).round()}%';
  }

  Future<void> _pickFontSize() async {
    final current = FontSizeController.instance.tier;
    final tier = await showModalBottomSheet<FontSizeTier>(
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
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('字体大小',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('放大界面文字，方便阅读',
                  style: TextStyle(fontSize: 12.5, color: kTextDim)),
            ),
            // 每个选项用对应缩放倍数预览文字，直观看到大小差异。
            ...FontSizeTier.values.map((t) => _fontSizeOption(ctx, t, current)),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (tier != null) {
      await FontSizeController.instance.setTier(tier);
      if (mounted) setState(() {});
    }
  }

  Widget _fontSizeOption(
      BuildContext ctx, FontSizeTier tier, FontSizeTier current) {
    final selected = current == tier;
    return ListTile(
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_off,
        color: selected ? kPrimary : kTextDim,
      ),
      title: Text(tier.label,
          style: TextStyle(
              color: kText,
              // 选项标题按该档位倍数放大，直观预览效果。
              fontSize: 16 * tier.factor,
              fontWeight: FontWeight.w500)),
      subtitle: Text(
        '${_fontSizeTierDesc(tier)} · 约 ${(tier.factor * 100).round()}%',
        style: TextStyle(color: kTextDim, fontSize: 12),
      ),
      onTap: () => Navigator.pop(ctx, tier),
    );
  }

  String _fontSizeTierDesc(FontSizeTier tier) {
    return switch (tier) {
      FontSizeTier.standard => '界面默认大小',
      FontSizeTier.large => '放大 25%',
      FontSizeTier.xLarge => '放大 50%',
    };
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

  /// 设置页「强制刷新数据」：先二次确认，再弹出带进度的对话框，
  /// 走 SyncService 全量重新拉取（清空本地增量水位）。
  Future<void> _forceRefresh() async {
    if (!_supabaseConfigured) {
      _toast('未配置云端同步，无法强制刷新');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('强制刷新数据？'),
        content: Text(
          '将清空本地数据并从云端重新加载全部业务数据，'
          '过程可能需要一些时间。确定继续吗？',
          style: TextStyle(color: kText, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('刷新'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ForceRefreshDialog(),
    );
    if (!mounted) return;
    _toast('已强制刷新完成');
  }

  /// 打开外部链接（下载页/安装包直链）：launchUrl 抛异常或返回 false 时
  /// 用页面统一的 toast 给出提示，避免点击后毫无反应。
  Future<void> _openExternal(String url) async {
    try {
      final ok = await launchUrl(Uri.parse(url),
          mode: LaunchMode.externalApplication);
      if (!ok && mounted) _toast('无法打开链接，请检查网络或浏览器');
    } catch (_) {
      if (mounted) _toast('无法打开链接，请检查网络或浏览器');
    }
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _divider() => const Divider(height: 1, indent: 52);
}

/// 强制刷新进度对话框：显示实时阶段文案与转圈，完成后可关闭。
class _ForceRefreshDialog extends StatefulWidget {
  const _ForceRefreshDialog();

  @override
  State<_ForceRefreshDialog> createState() => _ForceRefreshDialogState();
}

class _ForceRefreshDialogState extends State<_ForceRefreshDialog> {
  String _msg = '正在从云端重新加载全部数据…';
  bool _finished = false;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    try {
      await SyncService.instance.syncFromSupabase(
        force: true,
        onProgress: (s) {
          if (!mounted) return;
          setState(() => _msg = s.startsWith('完成') ? '正在更新本地数据…' : s);
        },
      );
      if (!mounted) return;
      setState(() {
        _finished = true;
        _msg = '本地数据已与云端一致';
      });
    } catch (e) {
      await ErrorLog.instance.write('force-sync', e);
      if (!mounted) return;
      setState(() {
        _error = true;
        _msg = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = !_finished && !_error;
    return AlertDialog(
      title: const Text('强制刷新'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            active
                ? Icons.cloud_sync
                : (_error ? Icons.error_outline : Icons.check_circle_outline),
            color: active ? kPrimary : (_error ? kWarn : kPrimary),
            size: 30,
          ),
          const SizedBox(height: 10),
          if (active)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            ),
          Text(_msg,
              style: TextStyle(color: kText, fontSize: 13.5),
              textAlign: TextAlign.center),
        ],
      ),
      actions: [
        if (!active)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
      ],
    );
  }
}
