/// 原生 App 平台：强制刷新页面。
///
/// 原生 App 不存在 Service Worker / 浏览器 HTTP 缓存导致"前端改了不生效"的问题，
/// 故不需要整页重载。这里做一次轻量软重绘，使运行期配置（如主题/字体）立即生效。
library;

import 'package:flutter/widgets.dart';

void forceRefreshPage() {
  WidgetsBinding.instance.reassembleApplication();
}
