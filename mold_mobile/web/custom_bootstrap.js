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

  // -------- Flutter 启动 --------
  if (!window._flutter) window._flutter = {};
  if (!_flutter.buildConfig) {
    console.error('[_bootstrap] _flutter.buildConfig 未就绪，无法启动 Flutter');
    return;
  }
  _flutter.loader
    .load({
      onEntrypointLoaded: function (engineInitializer) {
        engineInitializer
          .initializeEngine({ renderer: 'canvaskit', canvasKitBaseUrl: 'canvaskit/' })
          .then(function (appRunner) { return appRunner.runApp(); })
          .catch(function (e) {
            console.error('[_bootstrap] Flutter 启动失败:', e);
          });
      },
    })
    .catch(function (e) {
      console.error('[_bootstrap] _flutter.loader.load 失败:', e);
    });
})();
