// Cloudflare Workers 入口：直接把请求交给静态资源绑定 ASSETS 处理。
// build/web 下的 Flutter Web 产物（含本地化 canvaskit）由此同源托管。
export default {
  async fetch(request, env) {
    return env.ASSETS.fetch(request);
  },
};
