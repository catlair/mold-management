// Cloudflare Workers 入口（run_worker_first = true 包裹所有静态资源请求）。
// 职责：
//   1) 透明透传资源，不做任何预压缩协商。
//      原因：CF zone 开启了 Automatic Compression，会强制剥掉经 Worker 返回的
//      Content-Encoding 头，导致浏览器把 .br/.gz 压缩字节当作普通 JS 解析而白屏 /
//      加载卡在 0%。压缩交给 CF 自身处理（它能正确设置 Content-Encoding）。
//   2) 入口 JS 缓存破冰：main.dart.js / flutter.js 等入口脚本文件名固定、不带内容哈希，
//      一旦浏览器缓存了破损/旧版本，仅靠服务端缓存头无法主动使之失效。
//      因此对这些脚本的不带版本请求做 302 重定向到 `?v=<CACHE_BUST>` 变体，
//      强制浏览器拉取「不同 URL」的正确版本，无需用户手动清缓存即可解卡。
//      （CACHE_BUST 由 build_pwa.ps1 在每次构建时替换为时间戳）
//   3) 缓存策略：带内容哈希的文件 immutable 长缓存；入口 JS / index.html 短缓存 + 重新校验。
//   4) SPA fallback：非资源路径回退到 index.html，支持 PWA 子路由。
const CACHE_BUST = "__CACHE_BUST__";

// 入口脚本（文件名固定、无内容哈希，最容易被坏缓存卡住）。
const ENTRY_JS = ['/main.dart.js', '/flutter.js', '/flutter_bootstrap.js', '/custom_bootstrap.js'];

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;

    // 入口 JS 若未带版本参数，302 重定向到带版本戳的变体（破冰缓存）。
    if (ENTRY_JS.includes(path) && !url.searchParams.has('v')) {
      const dest = path + '?v=' + CACHE_BUST;
      return new Response(null, {
        status: 302,
        headers: { 'Location': dest, 'Cache-Control': 'no-store' },
      });
    }

    const assetUrl = new URL(url);
    let res = await env.ASSETS.fetch(new Request(assetUrl.toString(), request));

    // 非资源路径（如子路由 /screw/123）回退到 index.html，支持 SPA 路由。
    let servePath = path;
    if (res.status === 404) {
      const idx = new URL(url);
      idx.pathname = '/index.html';
      const r = await env.ASSETS.fetch(new Request(idx.toString(), request));
      if (r.status === 200) {
        res = r;
        servePath = '/index.html';
      }
    }

    const headers = new Headers(res.headers);
    const underlying = servePath;
    if (hashed(underlying) || /\/(canvaskit|assets)\//.test(underlying) ||
        /\.(wasm|png|jpe?g|webp|gif|ico|json|ttf|otf|woff2?|svg|css)$/i.test(underlying)) {
      headers.set('Cache-Control', 'public, max-age=31536000, immutable');
    } else if (/\.js$/.test(underlying)) {
      // 入口 JS 分两类：
      //  - 带 ?v=<时间戳> 版本戳的（由 index.html 引用 / 302 破冰产生）：URL 已含版本，内容稳定，
      //    可安全长缓存（immutable）。下次部署时间戳变化 → URL 变 → 旧缓存自动失效，无需 no-cache。
      //  - 不带版本戳的：走下面 no-cache，配合 302 破冰强制拉取正确版本。
      if (url.searchParams.has('v')) {
        headers.set('Cache-Control', 'public, max-age=31536000, immutable');
      } else {
        headers.set('Cache-Control', 'no-cache');
      }
    } else if (underlying === '/index.html') {
      // index.html 自身不带版本，必须每次拿最新（指向最新的 ?v= 入口脚本），故 no-cache。
      headers.set('Cache-Control', 'no-cache');
    }

    // arrayBuffer 重建响应，确保 Cache-Control 等自定义头不被边缘规范化覆盖。
    const buf = await res.arrayBuffer();
    return new Response(buf, { status: res.status, headers });
  },
};

// 文件名含内容哈希（Flutter 产物均带 8+ 位十六进制哈希）
function hashed(p) {
  return /[a-f0-9]{8,}\./i.test(p);
}
