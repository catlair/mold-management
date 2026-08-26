/// Supabase 同步页：云端真源配置已内置（内部员工 App），一键同步到本地。
/// Web（PWA）端：走 anon key + 登录会话（安全加固），无需配置密钥。
library;

import 'package:flutter/material.dart';
import 'package:tdesign_flutter/tdesign_flutter.dart';

import '../services/auth_service.dart';
import '../services/supabase_config.dart';
import '../services/sync_service.dart';
import 'theme.dart';

class SupabaseSettingsPage extends StatefulWidget {
  const SupabaseSettingsPage({super.key});

  @override
  State<SupabaseSettingsPage> createState() => _SupabaseSettingsPageState();
}

class _SupabaseSettingsPageState extends State<SupabaseSettingsPage> {
  bool _testing = false;
  bool _syncing = false;
  String? _status;

  Future<void> _test() async {
    if (!AuthService.instance.isLoggedIn) {
      setState(() => _status = '请先在「更多 → 账号」登录后使用');
      return;
    }
    if (!supabaseConfigured) {
      setState(() => _status = '未内置云端配置：请使用 build_apk.ps1 / build_pwa.ps1 注入 SUPABASE_URL / SUPABASE_ANON_KEY 后打包');
      return;
    }
    setState(() {
      _testing = true;
      _status = '正在测试连接…';
    });
    try {
      final client = builtInSupabaseClient();
      final count = await client.testConnection();
      setState(() => _status = '连接成功，云端螺丝 $count 条');
    } catch (e) {
      setState(() => _status = '连接失败：$e');
    } finally {
      setState(() => _testing = false);
    }
  }

  Future<void> _sync() async {
    if (!AuthService.instance.isLoggedIn) {
      setState(() => _status = '请先在「更多 → 账号」登录后使用');
      return;
    }
    if (!supabaseConfigured) {
      setState(() => _status = '未内置云端配置：请使用 build_apk.ps1 / build_pwa.ps1 注入 SUPABASE_URL / SUPABASE_ANON_KEY 后打包');
      return;
    }
    setState(() => _syncing = true);
    try {
      final result = await SyncService.instance.syncFromSupabase(
        onProgress: (stage) {
          if (mounted) setState(() => _status = stage);
        },
      );
      if (mounted) {
        setState(() => _status = '同步完成，共拉取 ${result.total} 条记录');
      }
    } catch (e) {
      if (mounted) setState(() => _status = '同步失败：$e');
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWeb = AuthService.instance.isWeb;
    final loggedIn = AuthService.instance.isLoggedIn;
    return Scaffold(
      backgroundColor: kBg,
      appBar: TDNavBar(
        title: 'Supabase 云端同步',
        backgroundColor: kSurface,
        titleColor: kText,
        backIconColor: kText,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: kPrimary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: kPrimary.withValues(alpha: 0.3)),
            ),
            child: Text(
              isWeb
                  ? 'Web 版（PWA）已内置云端配置并通过账号登录鉴权。'
                      '点击「同步数据到本地」从云端拉取全部业务数据到本地（IndexedDB）供离线浏览。'
                    : '云端真源配置已内置（内部员工专用），无需手动设置。点击「同步数据到本地」从云端拉取全部业务数据到本地供离线浏览；云端不可用时本地数据仍可用。',
              style: TextStyle(color: kTextDim, fontSize: 12.5, height: 1.5),
            ),
          ),
          _infoTile('云端地址', kBuiltInSupabaseUrl),
          const SizedBox(height: 8),
          _infoTile('登录状态', loggedIn ? '已登录（${AuthService.instance.currentUserLabel}）' : '未登录'),
          const SizedBox(height: 16),
          TDButton(
            text: _testing ? '测试中…' : '测试连接',
            type: TDButtonType.fill,
            theme: TDButtonTheme.primary,
            size: TDButtonSize.medium,
            disabled: _testing,
            iconWidget: const Icon(Icons.wifi_tethering, size: 18),
            onTap: _test,
          ),
          const SizedBox(height: 12),
          TDButton(
            text: _syncing ? '同步中…' : '同步数据到本地',
            type: TDButtonType.fill,
            theme: TDButtonTheme.defaultTheme,
            size: TDButtonSize.medium,
            disabled: _syncing,
            iconWidget: _syncing
                ? SizedBox(
                    width: 16, height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: kPrimary))
                : const Icon(Icons.cloud_download_outlined, size: 18),
            onTap: _sync,
          ),
          if (_status != null) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: kCard,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: kBorder),
              ),
              child: Text(_status!,
                  style: TextStyle(
                      color: kText, fontSize: 13, height: 1.4)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _infoTile(String label, String value) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kBorder),
      ),
      child: Row(
        children: [
          Text(label,
              style: TextStyle(
                  color: kTextDim, fontSize: 12.5, fontWeight: FontWeight.w500)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(value,
                style: TextStyle(
                    color: kText, fontSize: 13, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }
}
