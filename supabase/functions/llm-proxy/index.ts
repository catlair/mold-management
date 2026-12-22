// llm-proxy: Supabase Edge Function 版 LLM CORS 中继（与 mobile-web/worker/cf/llm_proxy/worker.js 同逻辑）。
//
// 为什么有第二份：OpenCode Zen 免费档按来源 IP 限流，Cloudflare Worker 的共享出口 IP
// 被打满（FreeUsageLimitError），免费无 Key 请求经 CF 出去基本必被限。
// Supabase Functions 从 AWS/Deno 出口走，IP 不同。客户端默认改用本代理。
//
// 设计（与 CF 版一致）：
//   - 不保存、不隐藏任何 API Key。Key 由客户端在 Authorization 头传入，原样转发。
//   - POST /chat/completions 等 OpenAI 兼容路径；X-Provider 头（或 body.provider）选上游。
//   - 客户端按 <base>/v1/xxx 请求，路径里的 /v1 剥掉——版本段由 provider.base 携带。
//
// 部署：Management API（CLI 在本机装不上）：POST /v1/projects/{ref}/functions/deploy

const PROVIDERS: Record<string, { base: string; label: string }> = {
  opencode: { base: 'https://opencode.ai/zen/v1', label: 'OpenCode Zen' },
  deepseek: { base: 'https://api.deepseek.com/v1', label: 'DeepSeek' },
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
  'http://localhost:5174',
  'http://localhost:5175',
  'http://127.0.0.1:5175',
];

function corsHeaders(origin: string | null): Record<string, string> {
  return {
    'Access-Control-Allow-Origin': origin && ALLOWED_ORIGINS.includes(origin) ? origin : ALLOWED_ORIGINS[0],
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization, X-Provider, apikey, x-client-info',
    'Access-Control-Max-Age': '86400',
  };
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get('origin');
  const cors = corsHeaders(origin);

  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: cors });
  }
  if (req.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405, headers: cors });
  }

  const url = new URL(req.url);
  // 兼容两种调用形式：<func>/v1/chat/completions 与 <func>/chat/completions；
  // 先剥掉 Edge Function 路由前缀，再剥客户端加的 /v1（版本段由 provider.base 携带）
  const rel = url.pathname.replace(/^.*\/llm-proxy/, '').replace(/^\/v1(?=\/|$)/, '') || '/chat/completions';

  let providerKey = req.headers.get('x-provider') || 'opencode';
  try {
    const b = await req.clone().json();
    if (b && typeof b.provider === 'string' && b.provider) providerKey = b.provider;
  } catch (_) {
    // body 解析失败不影响，继续用 header
  }
  const provider = PROVIDERS[providerKey];
  if (!provider) {
    return new Response(JSON.stringify({ error: `unknown provider: ${providerKey}` }), {
      status: 400,
      headers: { ...cors, 'Content-Type': 'application/json' },
    });
  }

  const upstream = provider.base + rel;
  const newHeaders = new Headers();
  for (const [k, v] of req.headers.entries()) {
    if (/^(host|cf-|origin|referer|accept-encoding|apikey|x-client-info|x-supabase)/i.test(k)) continue;
    newHeaders.set(k, v);
  }

  let upstreamRes: Response;
  try {
    upstreamRes = await fetch(upstream, {
      method: 'POST',
      headers: newHeaders,
      body: req.body,
    });
  } catch (e) {
    return new Response(JSON.stringify({ error: 'upstream request failed: ' + (e instanceof Error ? e.message : String(e)) }), {
      status: 502,
      headers: { ...cors, 'Content-Type': 'application/json' },
    });
  }

  const ct = upstreamRes.headers.get('content-type') || '';
  return new Response(upstreamRes.body, {
    status: upstreamRes.status,
    headers: { ...cors, 'Content-Type': ct },
  });
});
