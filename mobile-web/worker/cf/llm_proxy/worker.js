// mold-llm-proxy: Cloudflare Workers 纯 LLM CORS 中继。
//
// 设计（重要）：
//   - 不保存、不隐藏任何 API Key。Key 由客户端（PWA）在 Authorization 头传入，
//     Worker 原样转发给上游 LLM。
//   - 唯一职责：把 PWA 对第三方 LLM 的跨域请求转为服务端请求（服务端无 CORS），
//     并给响应加上 CORS 头，让浏览器能读到。
//   - 支持多服务商：PWA 通过 X-Provider 头（或 body.provider）选择上游 base URL。
//
// 用法（OpenAI 兼容）：
//   POST /v1/chat/completions
//   Headers:
//     Authorization: Bearer <用户自己的 API Key>   (透传)
//     X-Provider: opencode | deepseek | ...          (选上游)
//   Body: OpenAI chat/completions JSON
//
// 该 Worker 无需配置任何 secret。

const PROVIDERS = {
  opencode: { base: 'https://opencode.ai/zen/v1', label: 'OpenCode Zen' },
  deepseek: { base: 'https://api.deepseek.com', label: 'DeepSeek' },
  openai: { base: 'https://api.openai.com/v1', label: 'OpenAI' },
  glm: { base: 'https://open.bigmodel.cn/api/paas/v4', label: '智谱 GLM' },
  qwen: { base: 'https://dashscope.aliyuncs.com/compatible-mode/v1', label: '通义千问' },
};

const ALLOWED_ORIGINS = [
  'https://cy.thefish.icu',
  'https://pc.cy.thefish.icu', // PC Web 主链接
  'https://cyweb.thefish.icu', // PC Web 备用
  'http://127.0.0.1:8787',
  'http://localhost:8787',
  'http://localhost:5173',
  'http://127.0.0.1:5173',
];

function corsHeaders(origin) {
  return {
    'Access-Control-Allow-Origin': origin || '*',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization, X-Provider',
    'Access-Control-Max-Age': '86400',
  };
}

export default {
  async fetch(request, env) {
    const origin = request.headers.get('Origin') || '';
    const cors = corsHeaders(
      ALLOWED_ORIGINS.includes(origin) ? origin : ALLOWED_ORIGINS[0]
    );

    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: cors });
    }
    if (request.method !== 'POST') {
      return new Response('Method Not Allowed', { status: 405, headers: cors });
    }

    const url = new URL(request.url);
    if (!url.pathname.startsWith('/v1/')) {
      return new Response('Not Found', { status: 404, headers: cors });
    }

    // 选服务商
    let providerKey = request.headers.get('X-Provider') || 'opencode';
    try {
      const b = await request.clone().json();
      if (b && b.provider) providerKey = b.provider;
    } catch (_) {
      // body 解析失败不影响，继续用 header。
    }
    const provider = PROVIDERS[providerKey];
    if (!provider) {
      return new Response(
        JSON.stringify({ error: `unknown provider: ${providerKey}` }),
        { status: 400, headers: { ...cors, 'Content-Type': 'application/json' } }
      );
    }

    // 透传客户端 Authorization（用户自己的 Key），其余请求头复制。
    // 注意：客户端按 <base>/v1/chat/completions 形式请求，路径里的 /v1 必须剥掉——
    // 版本段由 provider.base 携带（如 opencode 的 /zen/v1），否则拼出 /zen/v1/v1/... 命中网页路由。
    const path = url.pathname.replace(/^\/v1(?=\/|$)/, '');
    const upstream = provider.base + path;
    const newHeaders = new Headers();
    for (const [k, v] of request.headers.entries()) {
      if (/^(host|cf-|origin|referer|accept-encoding)/i.test(k)) continue;
      newHeaders.set(k, v);
    }

    let upstreamRes;
    try {
      upstreamRes = await fetch(upstream, {
        method: 'POST',
        headers: newHeaders,
        body: request.body,
      });
    } catch (e) {
      return new Response(
        JSON.stringify({ error: 'upstream request failed: ' + e.message }),
        { status: 502, headers: { ...cors, 'Content-Type': 'application/json' } }
      );
    }

    const ct = upstreamRes.headers.get('content-type') || '';
    return new Response(upstreamRes.body, {
      status: upstreamRes.status,
      headers: { ...cors, 'Content-Type': ct },
    });
  },
};
