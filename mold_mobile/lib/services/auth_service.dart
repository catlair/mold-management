/// 认证服务（PWA 安全加固，仅 Web 端生效）。
///
/// 分流设计：
///   - Web（PWA）：用 anon key + Supabase Auth 固定账号登录（账号经 Auth 后台预置，
///     内部映射到固定邮箱 username@mold.local，signInWithPassword 返回官方 JWT，
///     token 自动存 localStorage，刷新不掉线）。未登录不可进入业务页。
///   - 非 Web（APK/桌面）：保持 secret key 直连现状，无登录流程，isLoggedIn 恒 true。
library;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;

import 'supabase_config.dart';

class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  /// 是否 Web（PWA）平台。
  bool get isWeb => kIsWeb;

  /// 是否已登录。非 Web 恒 true（secret key 直连，无需登录）。
  ///
  /// 注意：`Supabase.instance` getter 在未初始化时会直接抛异常（supabase_flutter
  /// 的既有行为），因此必须用 [_isInitialized] 先做安全判断，否则未初始化时
  /// 访问 `Supabase.instance.client` 会让整个 Widget 树构建失败（白屏）。
  bool get isLoggedIn {
    if (!kIsWeb) return true;
    if (!_isInitialized) return false;
    final session = Supabase.instance.client.auth.currentSession;
    return session != null && session.accessToken.isNotEmpty;
  }

  /// 安全判断 Supabase 是否已初始化（避免直接访问 `Supabase.instance` 抛异常）。
  bool get _isInitialized {
    try {
      return Supabase.instance.isInitialized;
    } catch (_) {
      return false;
    }
  }

  /// 初始化 Supabase（Web 用 anon key；非 Web 沿用 secret key 现状）。
  Future<void> ensureInitialized() async {
    if (_isInitialized) return;
    await Supabase.initialize(
      url: kBuiltInSupabaseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
      publishableKey: kIsWeb
          ? kBuiltInSupabaseAnonKey.trim()
          : kBuiltInSupabaseKey.trim(),
    );
  }

  /// 登录：账号 + 密码，内部映射固定邮箱 username@mold.local。
  /// 返回 null 表示成功；失败返回错误信息（用于就地提示）。
  Future<String?> login({
    required String username,
    required String password,
  }) async {
    if (!kIsWeb) return null; // 非 Web 无登录流程
    final email = '$username@mold.local';
    try {
      await Supabase.instance.client.auth
          .signInWithPassword(email: email, password: password);
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return '$e';
    }
  }

  /// 登出（Web 端清除 token；非 Web 无操作）。
  Future<void> logout() async {
    if (!kIsWeb) return;
    await Supabase.instance.client.auth.signOut();
  }

  /// 从当前 URL 查询参数解析「直连/预览」凭据。
  ///
  /// 支持两种键名：`u`/`user`（账号）+ `p`/`pwd`（密码）。
  /// 例：`https://域名/?u=chaoyi&p=Chaoyi%40View%232026`
  /// （密码中的 `@`/`#` 等特殊字符必须 URL 编码，否则会被当作参数分隔/锚点）。
  /// 仅 Web（PWA）生效，非 Web 返回 null。
  ({String username, String password})? get urlCredentials {
    if (!kIsWeb) return null;
    final qp = Uri.base.queryParameters;
    final u = (qp['u'] ?? qp['user'])?.trim();
    final p = qp['p'] ?? qp['pwd'];
    if (u == null || u.isEmpty || p == null || p.isEmpty) return null;
    return (username: u, password: p);
  }

  /// URL 直连登录：读取地址栏参数并登录。
  /// 返回 null 表示成功（或 URL 无凭据），失败返回错误信息。
  Future<String?> loginFromUrl() async {
    final cred = urlCredentials;
    if (cred == null) return null;
    return login(username: cred.username, password: cred.password);
  }

  /// 登录成功后清除地址栏中的账号/密码参数（用 History API 重写 URL，避免明文滞留）。
  /// 仅 Web 生效；失败静默忽略，不影响登录结果。
  void clearUrlCredentials() {
    if (!kIsWeb) return;
    try {
      final uri = Uri.base;
      final params = Map<String, String>.from(uri.queryParameters)
        ..remove('u')
        ..remove('p')
        ..remove('user')
        ..remove('pwd');
      final newQuery = params.entries
          .map((e) => '${e.key}=${e.value}')
          .join('&');
      final cleanUri = uri.replace(query: newQuery);
      web.window.history.replaceState(null, '', cleanUri.toString());
    } catch (e) {
      // 忽略：清除失败不阻塞登录成功
    }
  }

  /// 当前登录用户显示名（Web 端为邮箱前缀）。
  String get currentUserLabel {
    if (!kIsWeb) return '内部客户端（secret key）';
    if (!_isInitialized) return '未初始化';
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return '未登录';
    final email = user.email ?? '';
    if (email.isNotEmpty) return email.split('@').first;
    return user.id;
  }
}
