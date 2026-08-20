/// 自定义 Flutter 3.32+ 启动脚本 + PWA 安装钩子。
///
/// 1. 替换默认 flutter_bootstrap.js 的自动 load()：跳过 Service Worker
///    （CF Workers + 自定义域下 SW 容易卡住导致白屏；官方也标注 SW 已弃用），
///    显式 onEntrypointLoaded → initializeEngine → runApp。
/// 2. 强制 canvasKitBaseUrl 指向本地 /canvaskit/ 目录，避开 gstatic CDN。
/// 3. 暴露 window.__pwaCanInstall / window.__pwaPrompt 供 Dart 端 (PwaInstallService) 调用，
///    让 Flutter UI 提供"安装到桌面"按钮（替代浏览器默认的 beforeinstallprompt 流程）。
(function () {
  // -------- PWA 安装钩子 --------
  // beforeinstallprompt 在 PWA 可安装时由浏览器触发；e.preventDefault() 阻止浏览器
  // 自带横幅，把 deferredPrompt 存起来供我们的"安装"按钮调 prompt()。
  var deferredPrompt = null;
  window.__pwaCanInstall = false;
  window.addEventListener('beforeinstallprompt', function (e) {
    e.preventDefault();
    deferredPrompt = e;
    window.__pwaCanInstall = true;
    window.dispatchEvent(new CustomEvent('pwa-caninstall-changed'));
  });
  window.addEventListener('appinstalled', function () {
    deferredPrompt = null;
    window.__pwaCanInstall = false;
    window.dispatchEvent(new CustomEvent('pwa-caninstall-changed'));
  });
  // Dart 端通过 window.__pwaPrompt() 触发浏览器原生安装对话框，返回用户是否接受。
  window.__pwaPrompt = function () {
    if (!deferredPrompt) {
      return Promise.resolve(false);
    }
    var p = deferredPrompt;
    deferredPrompt = null;
    window.__pwaCanInstall = false;
    return p.prompt().then(function (choice) {
      return !!(choice && choice.outcome === 'accepted');
    });
  };

  // -------- 加载进度（平滑模拟 + 真实阶段衔接） --------
  // flutter.js loader 无逐字节下载进度回调，故用"阶段推进"：
  //   下载 main.dart.js 期间缓慢爬升 -> 脚本就绪(onload) -> 引擎初始化 -> runApp 完成。
  var __pwa = window.__pwaSetProgress || function () {};
  var pct = 0, timer = null;
  function tick() {
    // 未到下载完成前，缓动逼近 85%（避免卡死在 100%）
    if (pct < 85) { pct += Math.max(0.4, (85 - pct) * 0.015); __pwa(pct); }
    timer = setTimeout(tick, 120);
  }
  tick();
  // main.dart.js 通过 flutter.js 注入 <script>，监听其 onload 感知"下载完成"
  function onEntrypointLoaded() {
    if (timer) { clearTimeout(timer); timer = null; }
    // 引擎初始化中
    pct = 90; __pwa(pct, '正在初始化…');
  }

  // -------- Flutter 启动 --------
  if (!window._flutter) window._flutter = {};
  if (!_flutter.buildConfig) {
    console.error('[_bootstrap] _flutter.buildConfig 未就绪，无法启动 Flutter');
    if (window.__pwaDone) window.__pwaDone();
    return;
  }
  _flutter.loader
    .load({
      // 关键：canvaskit 引擎的实际下载地址由 loader.load({ config }) 的
      // config.canvasKitBaseUrl 决定（getCanvaskitBaseUrl 优先读它）。
      // 之前只传给 initializeEngine 导致 loader 阶段回退到 www.gstatic.com CDN，
      // 内网/受限网络访问 gstatic 被阻断 → ERR_CONNECTION_RESET → 引擎初始化卡死 90%。
      // 这里显式指到本地 /canvaskit/（build_pwa.ps1 已把 SDK 的 canvaskit 复制过去）。
      config: { canvasKitBaseUrl: 'canvaskit/' },
      onEntrypointLoaded: function (engineInitializer) {
        onEntrypointLoaded();
        engineInitializer
          .initializeEngine({ renderer: 'canvaskit', canvasKitBaseUrl: 'canvaskit/' })
          .then(function (appRunner) {
            // 引擎就绪，即将渲染首屏
            if (window.__pwaSetProgress) window.__pwaSetProgress(97, '即将完成…');
            return appRunner.runApp();
          })
          .then(function () {
            // runApp 完成：淡出加载层（Dart 首屏已接管）
            if (window.__pwaDone) window.__pwaDone();
          })
          .catch(function (e) {
            console.error('[_bootstrap] Flutter 启动失败:', e);
            if (window.__pwaDone) window.__pwaDone();
          });
      },
    })
    .catch(function (e) {
      console.error('[_bootstrap] _flutter.loader.load 失败:', e);
      if (window.__pwaDone) window.__pwaDone();
    });
})();
