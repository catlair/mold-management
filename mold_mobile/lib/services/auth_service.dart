/// 认证服务（员工账号登录，APK 与 PWA 均生效）。
///
/// 分流设计：
///   - 所有平台（APK/PWA）都用 anon key + Supabase Auth 员工账号登录：
///     账号经 Auth 后台预置，内部映射到固定邮箱 username@mold.local，
///     signInWithPassword 返回官方 JWT，token 自动存本地，刷新不掉线。
///     未登录不可进入业务页（_RootGate 门禁）。
///   - APK 与 PWA 均不再使用 secret key 直连免登录。
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_config.dart';
import 'url_credentials_stub.dart'
    if (dart.library.js_interop) 'url_credentials_web.dart' as url_credentials;

class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  /// 是否已初始化 Supabase（supabase_flutter 未初始化时访问会抛异常）。
  bool get _isInitialized {
    try {
      return Supabase.instance.isInitialized;
    } catch (_) {
      return false;
    }
  }

  /// 是否已登录。
  ///
  /// 注意：`Supabase.instance` getter 在未初始化时会直接抛异常（supabase_flutter
  /// 的既有行为），因此必须用 [_isInitialized] 先做安全判断，否则未初始化时
  /// 访问会让整个 Widget 树构建失败（白屏）。
  bool get isLoggedIn {
    if (!_isInitialized) return false;
    final session = Supabase.instance.client.auth.currentSession;
    return session != null && session.accessToken.isNotEmpty;
  }

  /// 初始化 Supabase（全平台均用 anon/publishable key + Auth 登录）。
  Future<void> ensureInitialized() async {
    if (_isInitialized) return;
    await Supabase.initialize(
      url: kBuiltInSupabaseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
      publishableKey: kBuiltInSupabaseAnonKey.trim(),
    );
  }

  /// 登录：账号 + 密码，内部映射固定邮箱 username@mold.local。
  /// 返回 null 表示成功；失败返回错误信息（用于就地提示）。
  Future<String?> login({
    required String username,
    required String password,
  }) async {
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

  /// 登出（清除本地 token）。
  Future<void> logout() async {
    if (!_isInitialized) return;
    await Supabase.instance.client.auth.signOut();
  }

  /// 从当前 URL 查询参数解析「直连/预览」凭据（仅 Web 生效）。
  ///
  /// 支持两种键名：`u`/`user`（账号）+ `p`/`pwd`（密码）。
  /// 例：`https://域名/?u=chaoyi&p=Chaoyi%40View%232026`
  /// （密码中的 `@`/`#` 等特殊字符必须 URL 编码，否则会被当作参数分隔/锚点）。
  /// 仅 Web（PWA）生效，APK 返回 null。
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
    url_credentials.clearUrlCredentialsImpl();
  }

  /// 当前登录用户显示名（邮箱前缀）。
  String get currentUserLabel {
    if (!_isInitialized) return '未初始化';
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return '未登录';
    final email = user.email ?? '';
    if (email.isNotEmpty) return email.split('@').first;
    return user.id;
  }

  /// 是否 Web 环境（PWA）。APK 返回 false。
  bool get isWeb => kIsWeb;
}
