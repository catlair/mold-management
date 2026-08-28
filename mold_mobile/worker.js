// Cloudflare Workers 入口（cy.thefish.icu）。
// 移动端 Web（Vue + TDesign，部署在 mobile-web/）替换原 Flutter PWA 后的边缘代理。
// 职责：
//   1) /updates/* 路由：从 Supabase Storage 公开 bucket 反向代理更新文件
//      （移动端 mobile.json / 桌面 update.json / APK 等），大文件做边缘缓存。
//   2) 资源透传 + SPA fallback：env.ASSETS 取 Pages 静态资源，非资源路径回退 /index.html。
//   3) 缓存策略：带内容哈希的资产 immutable 长缓存，index.html 与无版本入口 short-cache
//      + 重新校验（Vite 产物文件名自带哈希，无需 Flutter 时代的 302 破冰）。
//
// 历史说明：原版本含 main.dart.js / flutter.js 等 Flutter 入口脚本 302 破冰逻辑，
// 已随 Flutter PWA 退役移除（mobile-web Vite 产物自带内容哈希，文件名已含版本语义）。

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

    // 更新文件路由：置于资源透传之前，不参与 SPA fallback。
    if (path.startsWith('/updates/')) {
      return handleUpdates(request, url, ctx);
    }

    // 资源透传：env.ASSETS 指向部署时绑定的静态资源（mobile-web/dist，Vite 产物）。
    const assetUrl = new URL(url);
    let res = await env.ASSETS.fetch(new Request(assetUrl.toString(), request));
    let servePath = path;

    // SPA fallback：仅对「无扩展名」的 404 回退 index.html（业务路由如 /screw-spec/:id）。
    // 带扩展名的 404（版本更替后已被替换/删除的 js、css、图片等）必须原样 404——
    // 若把 HTML 伪装成 200+immutable 返回，旧页面懒加载该 chunk 时会把 HTML 当 JS
    // 执行并长缓存，白屏且无法自愈（Flutter 时代踩过的坑）。
    if (res.status === 404 && !/\.[a-z0-9]+$/i.test(path)) {
      // 用 / 取回 index.html：直接请求 /index.html 会被静态资源层 308 重定向到 /，拿不到 200
      const root = new URL(url);
      root.pathname = '/';
      const r = await env.ASSETS.fetch(new Request(root.toString(), request));
      if (r.status === 200) {
        res = r;
        servePath = '/index.html';
      }
    }

    const headers = new Headers(res.headers);
    if (hashed(servePath) || /\.(wasm|png|jpe?g|webp|gif|ico|json|ttf|otf|woff2?|svg|css)$/i.test(servePath)) {
      // 带内容哈希或已知长缓存类型：immutable。
      headers.set('Cache-Control', 'public, max-age=31536000, immutable');
    } else if (/\.js$/i.test(servePath)) {
      // 未识别出哈希的 js 兜底短缓存（正常 Vite 产物命中上面 hashed 分支）。
      headers.set('Cache-Control', 'no-cache');
    } else if (servePath === '/index.html') {
      // index.html 自身不带版本，必须每次拿最新（指向最新哈希的资源，故 no-cache）。
      headers.set('Cache-Control', 'no-cache');
    }

    // arrayBuffer 重建响应，确保 Cache-Control 等自定义头不被边缘规范化覆盖。
    const buf = await res.arrayBuffer();
    return new Response(buf, { status: res.status, headers });
  },
};

// 文件名含 Vite 内容哈希：产物固定为 `name-HASH.ext`（HASH 为 8 位大小写字母/数字/_/-，
// 如 index-DCmhhhUF.js、vue-vendor-DReMKp2D.js）。注意不能用 [a-f0-9]{8,}——
// Vite 哈希含大写字母，旧正则会漏判导致哈希资产被降级为 no-cache。
function hashed(p) {
  return /-[A-Za-z0-9_-]{8}\.[A-Za-z0-9]+$/i.test(p);
}
