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

// ---------------------------------------------------------------------------
// 附件私有桶代理 /att/*（2026-08-29 附件重构）：
//   mold-attachments 桶已改私有（未签名 URL 不再可读），各 Web 端统一经本代理读取：
//   - 鉴权：客户端带 Authorization: Bearer <Supabase access_token>，
//     Worker 转发 /auth/v1/user 校验登录态；校验结果按 token 指纹缓存 5 分钟，
//     避免每个附件请求都回源 auth（本地验签需要 JWT secret，此处用回源校验更简单）。
//   - 回源：service key（wrangler secret 注入，仅 Worker 端持有）读私有桶。
//   - 加速：对象按路径写入 CF Cache API 边缘缓存（immutable）；
//     缓存键不含 token（对象是全员共享的业务数据，命中前仍先校验登录态）。
//   - CORS：同源（cy.thefish.icu）+ 白名单放行 PC Web（cyweb.thefish.icu）跨域带凭据读取。
const ATT_ORIGIN = "https://xdujtbamwdvayishwzqi.supabase.co";
const ATT_BUCKET = "mold-attachments";

// ---------------------------------------------------------------------------
// Supabase API 反代 /api/supabase/*（2026-09-03）：
//   国内手机直连 *.supabase.co（AWS 托管）不稳/被拦截，导致 App 与网页版同步失败；
//   桌面端走公司网络/代理才通。统一把 supabase-js 的 base URL 改为本路径（同域），
//   由 CF 边缘回源 supabase.co，绕开直连。网页版（cy.thefish.icu）同源无需 CORS，
//   App 壳（tauri.localhost）跨域按白名单放行。鉴权全程透传客户端 Authorization，
//   仅用 env.SUPABASE_ANON_KEY 兜底 apikey（项目识别，等价同源 anon 角色）。
const SB_ORIGIN = "https://xdujtbamwdvayishwzqi.supabase.co";
const SB_ALLOWED_ORIGINS = [
  "https://cy.thefish.icu",
  "https://pc.cy.thefish.icu", // PC Web 主链接
  "https://cyweb.thefish.icu", // PC Web 备用
  "http://tauri.localhost",
  "tauri://localhost",
];
// Tauri App 壳（feat/mobile-tauri）：WebView origin 为 http://tauri.localhost（Android）
// / tauri://localhost（iOS），附件跨域 fetch 同样需放行（仍需带 Bearer 登录态，不放宽鉴权）。
const ATT_ALLOWED_ORIGINS = [
  "https://cy.thefish.icu",
  "https://pc.cy.thefish.icu", // PC Web 主链接
  "https://cyweb.thefish.icu", // PC Web 备用
  "http://tauri.localhost",
  "tauri://localhost",
];

async function sha256Hex(text) {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/** 校验 Bearer token 是否为有效登录会话；有效则返回 token（供回源复用），无效返回空串。 */
async function verifyUserToken(request, env, ctx) {
  const auth = request.headers.get("Authorization") || "";
  const token = auth.startsWith("Bearer ") ? auth.slice(7).trim() : "";
  if (!token) return "";

  const cache = caches.default;
  const authKey = new Request("https://att-auth-cache.internal/" + (await sha256Hex(token)));
  const cached = await cache.match(authKey);
  if (cached) return cached.status === 200 ? token : "";

  let ok = false;
  try {
    const resp = await fetch(ATT_ORIGIN + "/auth/v1/user", {
      headers: { apikey: env.SUPABASE_ANON_KEY ?? "", Authorization: "Bearer " + token },
    });
    ok = resp.status === 200;
  } catch {
    ok = false;
  }
  const mark = new Response(ok ? "ok" : "deny", {
    status: ok ? 200 : 403,
    headers: { "Cache-Control": "max-age=300" },
  });
  ctx.waitUntil(cache.put(authKey, mark.clone()));
  return ok ? token : "";
}

async function handleAttachment(request, url, env, ctx) {
  const origin = request.headers.get("Origin") ?? "";
  const cors = ATT_ALLOWED_ORIGINS.includes(origin) ? { "Access-Control-Allow-Origin": origin, Vary: "Origin" } : {};
  if (request.method === "OPTIONS") {
    return new Response(null, {
      status: 204,
      headers: { ...cors, "Access-Control-Allow-Headers": "Authorization", "Access-Control-Allow-Methods": "GET, OPTIONS", "Access-Control-Max-Age": "86400" },
    });
  }

  // 登录态校验前置：未登录即使边缘有缓存也不返回；有效 token 供回源复用。
  const token = await verifyUserToken(request, env, ctx);
  if (!token) {
    return new Response("Unauthorized", { status: 401, headers: cors });
  }

  const key = decodeURIComponent(url.pathname.slice("/att/".length));
  if (!key || key.includes("..") || key.includes("\\")) {
    return new Response("Bad Request", { status: 400, headers: cors });
  }

  // 缓存键只取路径（不带任何凭据），命中前已通过登录校验。
  const cache = caches.default;
  const cacheKey = new Request(url.origin + url.pathname);
  const cached = await cache.match(cacheKey);
  if (cached) return cached;

  let res;
  try {
    // 回源转发用户 JWT：私有桶 + /authenticated/ 路径，RLS att_bucket_select 放行 authenticated。
    // 不在 Worker 端持有 service key（更小的密钥面；附件读写 RLS 与各端一致）。
    res = await fetch(`${ATT_ORIGIN}/storage/v1/object/authenticated/${ATT_BUCKET}/${key}`, {
      headers: { apikey: env.SUPABASE_ANON_KEY ?? "", Authorization: "Bearer " + token },
    });
  } catch {
    return new Response("Upstream Error", { status: 502, headers: cors });
  }
  if (res.status !== 200) {
    return new Response(res.body, { status: res.status, headers: cors });
  }

  const headers = new Headers(res.headers);
  headers.set("Cache-Control", "public, max-age=31536000, immutable");
  for (const [k, v] of Object.entries(cors)) headers.set(k, v);
  const resp = new Response(res.body, { status: 200, headers });
  ctx.waitUntil(cache.put(cacheKey, resp.clone()));
  return resp;
}

// Supabase API 反代：透传所有方法/头，兜底 apikey，按源返回 CORS。
async function handleSupabase(request, url, env) {
  const origin = request.headers.get("Origin") ?? "";
  const allowOrigin = SB_ALLOWED_ORIGINS.includes(origin) ? origin : "*";
  const cors = { "Access-Control-Allow-Origin": allowOrigin, Vary: "Origin" };
  if (request.method === "OPTIONS") {
    return new Response(null, {
      status: 204,
      headers: {
        ...cors,
        "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type, range, range-unit, prefer, accept, accept-profile, x-supabase-api-version, x-upsert",
        "Access-Control-Allow-Methods": "GET, POST, PUT, PATCH, DELETE, OPTIONS",
        "Access-Control-Max-Age": "86400",
      },
    });
  }

  const target = SB_ORIGIN + url.pathname.slice("/api/supabase".length) + url.search;
  const headers = new Headers(request.headers);
  // 去掉可能干扰回源或触发 CORS 预检的逐跳头
  headers.delete("host");
  headers.delete("origin");
  headers.delete("referer");
  headers.delete("connection");
  if (!headers.has("apikey")) {
    headers.set("apikey", env.SUPABASE_ANON_KEY ?? "");
  }

  let res;
  try {
    res = await fetch(target, {
      method: request.method,
      headers,
      body: request.method === "GET" || request.method === "HEAD" ? undefined : request.body,
      redirect: "follow",
    });
  } catch {
    return new Response("Upstream Error", { status: 502, headers: cors });
  }
  const out = new Headers(res.headers);
  out.set("Access-Control-Allow-Origin", allowOrigin);
  out.set("Vary", "Origin");
  return new Response(res.body, { status: res.status, headers: out });
}

// /updates/* 路由：从 Supabase 拉取并做边缘缓存。
// - exe/apk：首次回源后用 Cache API 写入边缘，后续直接命中；响应头 immutable 长缓存。
// - json：每次回源（no-cache），保证发布立即可见。
async function handleUpdates(request, url, ctx) {
  const key = decodeURIComponent(url.pathname.slice('/updates/'.length));
  const isLarge = key.endsWith('.exe') || key.endsWith('.apk') || key.endsWith('.tar.gz');
  // 更新文件为公开资源（manifest/bundle），App 壳（tauri.localhost）跨域拉取需放行 CORS；
  // 此前缺 CORS 导致壳内 fetch 被拦 → 取不到新包 → 误报「已是最新」、App 卡在内置 0.2.5。
  const cors = { "Access-Control-Allow-Origin": "*", Vary: "Origin" };
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: { ...cors, "Access-Control-Allow-Methods": "GET, OPTIONS", "Access-Control-Max-Age": "86400" } });
  }

  // 命中边缘缓存直接返回。
  const cache = caches.default;
  if (isLarge) {
    const cached = await cache.match(request);
    if (cached) {
      return new Response(cached.body, { status: cached.status, headers: { ...cached.headers, ...cors } });
    }
  }

  const originUrl = UPDATE_ORIGIN + '/' + key;
  let res;
  try {
    res = await fetch(originUrl);
  } catch (e) {
    return new Response('Upstream Error', { status: 502, headers: cors });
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
  for (const [k, v] of Object.entries(cors)) headers.set(k, v);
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

    // 附件私有桶代理：认证用户读取，CF 边缘缓存加速（置于资源透传之前）。
    if (path.startsWith('/att/')) {
      return handleAttachment(request, url, env, ctx);
    }

    // Supabase API 反代：屏蔽国内直连 supabase.co 不稳定（App 与网页版同步统一走 CF）。
    if (path.startsWith('/api/supabase/')) {
      return handleSupabase(request, url, env);
    }

    // 资源透传：env.ASSETS 指向部署时绑定的静态资源（mobile-web/dist，Vite 产物）。
    // SW 入口必须绕开 CF 边缘缓存：实测 /sw.js（no-cache）被边缘 HIT 旧副本且不回源，
    // 新版本发布后手机端 SW 更新检查永远拿到旧脚本、长期停在 waiting——
    // 用户始终运行旧 precache（表现为更新不生效、新功能不出现）。
    // 方案：/sw.js 按 307 跳转到内容寻址的 /sw.<hash8>.js（307 默认不进边缘缓存；
    // 内容寻址 URL 每次部署必然变化，且可安全 immutable 长缓存）。
    if (path === '/sw.js') {
      const swUrl = new URL(url);
      swUrl.pathname = '/sw.js';
      const swRes = await env.ASSETS.fetch(new Request(swUrl.toString(), request));
      if (swRes.status === 200) {
        const swBuf = await swRes.arrayBuffer();
        const digest = await crypto.subtle.digest('SHA-256', swBuf);
        const h = [...new Uint8Array(digest)].slice(0, 4).map((b) => b.toString(16).padStart(2, '0')).join('');
        return new Response(null, {
          status: 307,
          headers: { Location: `/sw.${h}.js`, 'Cache-Control': 'no-store' },
        });
      }
    }
    if (/^\/sw\.[0-9a-f]{8}\.js$/.test(path)) {
      // 内容寻址的 SW 脚本本体：同一 URL 内容永不变，immutable 安全
      const swUrl = new URL(url);
      swUrl.pathname = '/sw.js';
      const swRes = await env.ASSETS.fetch(new Request(swUrl.toString(), request));
      if (swRes.status === 200) {
        const swBuf = await swRes.arrayBuffer();
        return new Response(swBuf, {
          headers: {
            'Content-Type': 'application/javascript; charset=utf-8',
            'Cache-Control': 'public, max-age=31536000, immutable',
            'Service-Worker-Allowed': '/',
          },
        });
      }
    }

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
    if (servePath === '/sw.js' || servePath === '/registerSW.js' || servePath === '/manifest.webmanifest') {
      // Service Worker 入口与注册脚本：必须 no-store。no-cache 允许边缘「存了再校验」，
      // 实测 CF 会直接 HIT 旧副本不回源——新版本发布后手机端 SW 长期停在 waiting，
      // 用户始终拿到旧 precache（表现为更新不生效、新功能不出现，只能手动强制刷新）。
      headers.set('Cache-Control', 'no-store');
    } else if (hashed(servePath) || /\.(wasm|png|jpe?g|webp|gif|ico|json|ttf|otf|woff2?|svg|css)$/i.test(servePath)) {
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
