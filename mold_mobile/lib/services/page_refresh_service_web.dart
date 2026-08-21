/// Web 平台：强制刷新页面。
///
/// 通过 window.location.reload() 重新加载整页：
///   - index.html 本身 Cache-Control: no-cache，每次都会回源拿到最新版本，
///     其中引用的入口脚本已是本次部署的新 ?v=<时间戳> 戳；
///   - 入口 JS（main.dart.js 等）文件名固定，但 Worker 对其不带版本请求做 302
///     重定向到 ?v=<CACHE_BUST> 变体，戳随构建变化 → URL 变化 → 旧缓存自动失效。
/// 因此一次 reload 即可彻底绕开浏览器对已加载旧 JS 的缓存，应用最新前端。
library;

import 'package:web/web.dart' as web;

void forceRefreshPage() {
  web.window.location.reload();
}
