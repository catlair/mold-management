/// WebDAV 设置页：配置坚果云账号（凭据存 Android Keystore）。
library;

import 'package:flutter/material.dart';

import '../services/manifest.dart';
import '../services/sync_service.dart';
import 'theme.dart';

class WebDavSettingsPage extends StatefulWidget {
  const WebDavSettingsPage({super.key});

  @override
  State<WebDavSettingsPage> createState() => _WebDavSettingsPageState();
}

class _WebDavSettingsPageState extends State<WebDavSettingsPage> {
  final _url = TextEditingController();
  final _remotePath = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _loading = true;
  bool _saving = false;

  static const _defaultUrl = 'https://dav.jianguoyun.com/dav/我的坚果云/';
  static const _defaultPath = 'mold-management.moldpkg';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await SyncService.instance.loadCredential();
    if (!mounted) return;
    setState(() {
      _url.text = c?.url ?? _defaultUrl;
      _remotePath.text = c?.remotePath ?? _defaultPath;
      _username.text = c?.username ?? '';
      _password.text = c?.password ?? '';
      _loading = false;
    });
  }

  Future<void> _save() async {
    final url = _url.text.trim();
    final path = _remotePath.text.trim();
    final user = _username.text.trim();
    final pass = _password.text;
    if (url.isEmpty || user.isEmpty || pass.isEmpty) {
      _toast('地址、账号、应用密码不能为空');
      return;
    }
    if (!url.startsWith('https://')) {
      _toast('WebDAV 地址必须使用 HTTPS');
      return;
    }
    setState(() => _saving = true);
    await SyncService.instance.saveCredential(
      WebDavCredential(
        url: url,
        remotePath: path.isEmpty ? _defaultPath : path,
        username: user,
        password: pass,
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    _toast('已保存，返回首页点击「同步」即可拉取数据');
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(title: const Text('WebDAV 设置')),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: kPrimary))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const _TipCard(
                  icon: Icons.cloud_outlined,
                  text: '数据通过坚果云 WebDAV 与桌面版互通。'
                      '请使用与桌面版相同的账号与应用密码（坚果云网页端生成，'
                      '非登录密码）。应用密码仅保存在本机安全存储中。',
                ),
                const SizedBox(height: 16),
                const _FieldLabel('WebDAV 地址'),
                const SizedBox(height: 6),
                TextField(
                  controller: _url,
                  style: const TextStyle(color: kText),
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(hintText: 'https://dav.jianguoyun.com/dav/我的坚果云/'),
                ),
                const SizedBox(height: 14),
                const _FieldLabel('远端文件路径'),
                const SizedBox(height: 6),
                TextField(
                  controller: _remotePath,
                  style: const TextStyle(color: kText),
                  decoration: const InputDecoration(hintText: 'mold-management.moldpkg'),
                ),
                const SizedBox(height: 14),
                const _FieldLabel('坚果云账号（邮箱）'),
                const SizedBox(height: 6),
                TextField(
                  controller: _username,
                  style: const TextStyle(color: kText),
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(hintText: '登录邮箱'),
                ),
                const SizedBox(height: 14),
                const _FieldLabel('应用密码'),
                const SizedBox(height: 6),
                TextField(
                  controller: _password,
                  style: const TextStyle(color: kText),
                  // 明文显示：Android 安全键盘无法粘贴，明文便于复制粘贴坚果云应用密码
                  obscureText: false,
                  decoration: const InputDecoration(
                    hintText: '坚果云应用密码（非登录密码）',
                  ),
                ),
                const SizedBox(height: 6),
                const Text('密码明文显示，方便复制粘贴（仅保存在本机应用数据中）',
                    style: TextStyle(color: kTextDim, fontSize: 11)),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: kPrimary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.save_outlined, size: 20),
                  label: const Text('保存设置', style: TextStyle(fontSize: 16)),
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () async {
                    await SyncService.instance.clearCredential();
                    _toast('已清除本地保存的凭据');
                  },
                  child: const Text('清除已保存的凭据',
                      style: TextStyle(color: kTextDim)),
                ),
              ],
            ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(text,
        style: const TextStyle(
            color: kText, fontSize: 13.5, fontWeight: FontWeight.w500));
  }
}

class _TipCard extends StatelessWidget {
  final IconData icon;
  final String text;
  const _TipCard({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kPrimary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kPrimary.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: kPrimary, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style: const TextStyle(color: kTextDim, fontSize: 12.5, height: 1.5)),
          ),
        ],
      ),
    );
  }
}
