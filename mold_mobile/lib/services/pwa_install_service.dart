/// PWA 安装服务条件导出入口。
///
/// 同一套 PwaInstallService 接口，两个平台实现：
///   - io 平台：pwa_install_service_io.dart（永远不可安装）
///   - Web 平台：pwa_install_service_web.dart（监听浏览器 beforeinstallprompt，
///     暴露"安装到桌面"入口；安装完成或不可用时自动同步状态）
library;

export 'pwa_install_service_io.dart'
    if (dart.library.js_interop) 'pwa_install_service_web.dart';
