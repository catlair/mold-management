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
const CACHE_BUST = "1787408367";

// 入口脚本（文件名固定、无内容哈希，最容易被坏缓存卡住）。
const ENTRY_JS = ['/main.dart.js', '/flutter.js', '/flutter_bootstrap.js', '/custom_bootstrap.js'];

// 更新文件源站（Supabase Storage 公开 bucket，匿名 GET 无需鉴权）。
// 桌面端 update.json / 安装包、移动端 mobile.json / APK 均从该路径反向代理，
// 大文件（exe/apk）经 CF Cache API 缓存到边缘，避免每次回源慢速 Supabase。
const UPDATE_ORIGIN = "https://xdujtbamwdvayishwzqi.supabase.co/storage/v1/object/public/mold-updates";

// /updates/* 路由：从 Supabase 拉取并做边缘缓存。
// - exe/apk：首次回源后用 Cache API 写入边缘，后续直接命中；响应头 immutable 长缓存。
// - json：每次回源（no-cache），保证发布立即可见。
async function handleUpdates(request, url, ctx) {
  const key = decodeURIComponent(url.pathname.slice('/updates/'.length));
  const isLarge = key.endsWith('.exe') || key.endsWith('.apk');

  // 命中边缘缓存直接返回。
  const cache = caches.default;
  if (isLarge) {
    const cached = await cache.match(request);
    if (cached) return cached;
  }

  const originUrl = UPDATE_ORIGIN + '/' + key;
  let res;
  try {
    res = await fetch(originUrl);
  } catch (e) {
    return new Response('Upstream Error', { status: 502 });
  }
  if (res.status !== 200) {
    // 源站未命中（404 等）直接透传状态码，绝不下沉到 SPA fallback。
    return new Response(res.body, { status: res.status, headers: res.headers });
  }

  const headers = new Headers(res.headers);
  if (isLarge) {
    headers.set('Cache-Control', 'public, max-age=31536000, immutable');
  } else {
    headers.set('Cache-Control', 'no-cache');
  }
  const resp = new Response(res.body, { status: 200, headers });
  if (isLarge) {
    ctx.waitUntil(cache.put(request, resp.clone()));
  }
  return resp;
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const path = url.pathname;

    // 更新文件路由：置于资源透传之前，不参与 PWA SPA fallback。
    if (path.startsWith('/updates/')) {
      return handleUpdates(request, url, ctx);
    }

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
