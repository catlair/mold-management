/// PWA 登录页（安全加固，仅 Web 端显示）。
///
/// 固定账号 + 密码登录：账号为内部预设（如工号/姓名拼音），后端映射固定邮箱
/// username@mold.local，经 Supabase Auth signInWithPassword 换取官方 JWT，
/// token 存 localStorage，刷新不掉线。禁止注册。
/// 设计：居中卡片 + 渐变背景，加载态与错误就地反馈，宽屏下悬浮卡片。
library;

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import 'theme.dart';

class LoginPage extends StatefulWidget {
  /// 登录成功回调（由 main.dart 的分流门禁传入，切换显示 HomeShell）。
  final VoidCallback onLoginSuccess;

  /// 初始错误提示（URL 直连自动登录失败时由门禁传入展示，用户可改用手动登录）。
  final String? initialError;
  const LoginPage({super.key, required this.onLoginSuccess, this.initialError});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _obscure = true;
  bool _loading = false;
  late String? _error = widget.initialError;

  @override
  void dispose() {
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final username = _usernameCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = '请输入账号和密码');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final error = await AuthService.instance.login(
      username: username,
      password: password,
    );
    if (!mounted) return;
    setState(() => _loading = false);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    // 登录成功，通知门禁切换进入业务主界面。
    widget.onLoginSuccess();
  }

  @override
  Widget build(BuildContext context) {
    // 宽屏下卡片悬浮居中；手机宽度下接近全屏。
    final isWide = MediaQuery.sizeOf(context).width > 560;
    return Scaffold(
      backgroundColor: kBg,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              kPrimary.withValues(alpha: 0.16),
              kBg,
              kPrimary.withValues(alpha: 0.06),
            ],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 28, vertical: 32),
                decoration: BoxDecoration(
                  color: kCard,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: kBorder),
                  boxShadow: isWide
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 32,
                            offset: const Offset(0, 12),
                          ),
                        ]
                      : null,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 图标
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [kPrimary, kPrimary.withValues(alpha: 0.7)],
                        ),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: const Icon(Icons.handyman_outlined,
                          color: Colors.white, size: 36),
                    ),
                    const SizedBox(height: 16),
                    Text('模具管理',
                        style: TextStyle(
                            color: kText,
                            fontSize: 22,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text('员工账号登录',
                        style: TextStyle(color: kTextDim, fontSize: 13)),
                    const SizedBox(height: 28),
                    // 账号
                    TextField(
                      controller: _usernameCtrl,
                      enabled: !_loading,
                      style: TextStyle(color: kText),
                      decoration: InputDecoration(
                        labelText: '账号',
                        hintText: '请输入预设账号（如工号/姓名拼音）',
                        prefixIcon: const Icon(Icons.person_outline),
                        filled: true,
                        fillColor: kSurface,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: kBorder),
                        ),
                      ),
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 14),
                    // 密码
                    TextField(
                      controller: _passwordCtrl,
                      enabled: !_loading,
                      obscureText: _obscure,
                      style: TextStyle(color: kText),
                      decoration: InputDecoration(
                        labelText: '密码',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            color: kTextDim,
                          ),
                          onPressed: () =>
                              setState(() => _obscure = !_obscure),
                        ),
                        filled: true,
                        fillColor: kSurface,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: kBorder),
                        ),
                      ),
                      autocorrect: false,
                      onSubmitted: (_) => _login(),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: kWarn.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: kWarn.withValues(alpha: 0.4)),
                        ),
                        child: Text(_error!,
                            style:
                                TextStyle(color: kWarn, fontSize: 12.5)),
                      ),
                    ],
                    const SizedBox(height: 20),
                    // 登录按钮
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton(
                        onPressed: _loading ? null : _login,
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: _loading
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Text('登录', style: TextStyle(fontSize: 15)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text('仅限内部员工使用 · 账号由管理员预置',
                        style: TextStyle(color: kTextDim, fontSize: 11.5)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
