// Cloudflare Workers 入口（run_worker_first = true 包裹所有静态资源请求）：
//   1) 预压缩内容协商：客户端支持 br/gzip 且存在同名 .br/.gz 变体时直接返回，
//      避免 14.5MB 的 main.dart.js 以明文传输。
//      （注：CF auto-compress 对经 Worker 返回的响应不自动压缩，必须由本脚本设置 Content-Encoding）
//   2) 缓存策略：带内容哈希的文件 imutable 长缓存；入口 JS 短缓存。
export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;
    const enc = request.headers.get('accept-encoding') || '';

    // 剥掉可能的 .br / .gz 后缀，得到"底层"路径与压缩类型
    let underlying = path;
    let explicitEnc = null;
    if (underlying.endsWith('.br')) { underlying = underlying.slice(0, -3); explicitEnc = 'br'; }
    else if (underlying.endsWith('.gz')) { underlying = underlying.slice(0, -3); explicitEnc = 'gzip'; }

    const compressible = /\.(js|wasm|json|dart|css|svg|txt|bin|ttf|otf|map)$/i.test(underlying);

    let servePath = path;
    let contentEncoding = explicitEnc;
    if (compressible && !explicitEnc) {
      if (enc.includes('br') && (await exists(env, new URL(underlying + '.br', url)))) {
        servePath = underlying + '.br'; contentEncoding = 'br';
      } else if (enc.includes('gzip') && (await exists(env, new URL(underlying + '.gz', url)))) {
        servePath = underlying + '.gz'; contentEncoding = 'gzip';
      }
    }

    const assetUrl = new URL(url);
    assetUrl.pathname = servePath;
    const res = await env.ASSETS.fetch(new Request(assetUrl.toString(), request));
    const headers = new Headers(res.headers);
    if (contentEncoding) headers.set('Content-Encoding', contentEncoding);

    // 缓存策略（按底层扩展名判断）
    if (hashed(underlying) || /\/(canvaskit|assets)\//.test(underlying) ||
        /\.(wasm|png|jpe?g|webp|gif|ico|json|ttf|otf|woff2?|svg|css)$/i.test(underlying)) {
      headers.set('Cache-Control', 'public, max-age=31536000, immutable');
    } else if (/\.js$/.test(underlying)) {
      headers.set('Cache-Control', 'public, max-age=3600');
    }

    // 关键：CF 资产响应流会被边缘规范化并剥离 Content-Encoding / 覆盖 Cache-Control。
    // 统一用 arrayBuffer 重建响应，绕开该规范化，确保 Content-Encoding 与 Cache-Control 生效。
    const buf = await res.arrayBuffer();
    return new Response(buf, { status: res.status, headers });
  },
};

// 文件名含内容哈希（Flutter 产物均带 8+ 位十六进制哈希）
function hashed(p) {
  return /[a-f0-9]{8,}\./i.test(p);
}
// 用 Range-GET 探测变体是否存在（HEAD 在 ASSETS 绑定下不稳定）
async function exists(env, variantUrl) {
  try {
    const r = await env.ASSETS.fetch(
      new Request(variantUrl.toString(), { method: 'GET', headers: { range: 'bytes=0-0' } })
    );
    return r.status === 200 || r.status === 206;
  } catch {
    return false;
  }
}
