/// PWA 安装服务（io 平台）：非 Web 永远不可安装。
library;

class PwaInstallService {
  PwaInstallService._();
  static final PwaInstallService instance = PwaInstallService._();

  /// io 端无 PWA 安装概念；始终 false。
  bool get canInstall => false;

  /// 监听占位（io 端不会触发变化）。
  Stream<bool> get changes => const Stream.empty();

  /// 触发浏览器安装提示。io 端直接返回 false。
  Future<bool> promptInstall() async => false;
}
