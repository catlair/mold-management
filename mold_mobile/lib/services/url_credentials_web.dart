/// Web（PWA）平台实现：用 History API 清除地址栏中的账号/密码参数，
/// 避免直连凭据明文滞留地址栏。
library;

import 'package:web/web.dart' as web;

void clearUrlCredentialsImpl() {
  try {
    final uri = Uri.base;
    final params = Map<String, String>.from(uri.queryParameters)
      ..remove('u')
      ..remove('p')
      ..remove('user')
      ..remove('pwd');
    final newQuery = params.entries.map((e) => '${e.key}=${e.value}').join('&');
    final cleanUri = uri.replace(query: newQuery);
    web.window.history.replaceState(null, '', cleanUri.toString());
  } catch (_) {
    // 忽略：清除失败不阻塞登录结果
  }
}
