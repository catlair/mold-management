// mold-attachments: Cloudflare Workers R2 附件存储。
//
// 设计：附件二进制存 CF R2（大流量、CF 网络好），元数据仍存 Supabase attachments_meta 表。
// 本 Worker 只负责二进制的上传/下载/删除。
//
// 鉴权：上传/删除需带 Authorization: Bearer <ATTACH_TOKEN>（CF secret），
// 下载公开可访问（图纸为内部分发，依赖不对外泄露的 URL）。
//
// 路由：
//   PUT    /api/attachments/:key  上传（body 为二进制；可选 query ?filename= 记录）
//   GET    /api/attachments/:key  下载（返回二进制，带 content-type）
//   HEAD   /api/attachments/:key  元信息
//   DELETE /api/attachments/:key  删除
//
// secrets（CF Dashboard 配置）：
//   ATTACH_TOKEN  共享鉴权 token（PC/移动端调用时携带）

const ALLOWED_ORIGINS = [
  'https://cy.thefish.icu',
  'http://127.0.0.1:8787',
  'http://localhost:8787',
];

function corsHeaders(origin) {
  return {
    'Access-Control-Allow-Origin': origin || '*',
    'Access-Control-Allow-Methods': 'GET, HEAD, PUT, DELETE, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization, X-Filename',
    'Access-Control-Max-Age': '86400',
  };
}

// 只允许安全字符的 key，防止路径穿越。
function sanitizeKey(key) {
  const k = (key || '').replace(/^\/+/, '');
  if (!k || k.length > 500 || /\.\./.test(k) || /[\/\\]\s*$/.test(k)) {
    return null;
  }
  return k;
}

export default {
  async fetch(request, env, ctx) {
    const origin = request.headers.get('Origin') || '';
    const cors = corsHeaders(
      ALLOWED_ORIGINS.includes(origin) ? origin : ALLOWED_ORIGINS[0]
    );
    const url = new URL(request.url);

    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: cors });
    }

    const m = url.pathname.match(/^\/api\/attachments\/([^/]+)$/);
    if (!m) {
      return new Response('Not Found', { status: 404, headers: cors });
    }
    const key = sanitizeKey(m[1]);
    if (!key) {
      return new Response('Bad key', { status: 400, headers: cors });
    }

    // 上传/删除需鉴权
    if (request.method === 'PUT' || request.method === 'DELETE') {
      const auth = request.headers.get('Authorization') || '';
      const expected = 'Bearer ' + (env.ATTACH_TOKEN || '');
      if (auth !== expected || !env.ATTACH_TOKEN) {
        return new Response('Unauthorized', { status: 401, headers: cors });
      }
    }

    const bucket = env.MOLD_ATTACHMENTS;
    if (!bucket) {
      return new Response('R2 bucket not bound', { status: 500, headers: cors });
    }

    switch (request.method) {
      case 'PUT': {
        const contentType = request.headers.get('Content-Type') || 'application/octet-stream';
        const filename = request.headers.get('X-Filename') || key;
        await bucket.put(key, request.body, {
          httpMetadata: {
            contentType,
            contentDisposition: `inline; filename="${filename.replace(/"/g, '')}"`,
          },
        });
        return new Response(JSON.stringify({ ok: true, key }), {
          status: 200,
          headers: { ...cors, 'Content-Type': 'application/json' },
        });
      }
      case 'GET':
      case 'HEAD': {
        const obj = await bucket.get(key);
        if (!obj) {
          return new Response('Not Found', { status: 404, headers: cors });
        }
        const headers = {
          ...cors,
          'Content-Type': obj.httpMetadata?.contentType || 'application/octet-stream',
          'Content-Length': obj.size,
          'Cache-Control': 'public, max-age=31536000, immutable',
        };
        if (obj.httpMetadata?.contentDisposition) {
          headers['Content-Disposition'] = obj.httpMetadata.contentDisposition;
        }
        return new Response(request.method === 'HEAD' ? null : obj.body, {
          status: 200,
          headers,
        });
      }
      case 'DELETE': {
        // 同步删除 PDF 首页缩略图（.thumb.jpg / .thumb.png），缺失不报错
        await Promise.allSettled([
          bucket.delete(key),
          bucket.delete(key + '.thumb.jpg'),
          bucket.delete(key + '.thumb.png'),
        ]);
        return new Response(JSON.stringify({ ok: true, key }), {
          status: 200,
          headers: { ...cors, 'Content-Type': 'application/json' },
        });
      }
      default:
        return new Response('Method Not Allowed', { status: 405, headers: cors });
    }
  },
};
