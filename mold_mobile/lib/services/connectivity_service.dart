/// 在线状态监听服务（基于 connectivity_plus，支持 Web navigator.onLine）。
/// 用于 B1 方案离线写入禁用：离线时写入口置灰并提示「当前离线，仅可浏览」。
library;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

class ConnectivityService {
  ConnectivityService._();
  static final ConnectivityService instance = ConnectivityService._();

  bool _online = true;
  final ValueNotifier<bool> onlineNotifier = ValueNotifier<bool>(true);

  bool get isOnline => _online;

  /// 初始化并订阅网络状态变化。
  void init() {
    Connectivity().onConnectivityChanged.listen((results) {
      // connectivity_plus 6.x：results 为 List<ConnectivityResult>
      final hasNet = results.any((r) => r != ConnectivityResult.none);
      _update(hasNet);
    });
    // 立即探测一次
    Connectivity().checkConnectivity().then((results) {
      final hasNet = results.any((r) => r != ConnectivityResult.none);
      _update(hasNet);
    }).catchError((_) {
      // Web 下 checkConnectivity 可能抛异常，保持默认在线
    });
  }

  void _update(bool online) {
    if (_online != online) {
      _online = online;
      onlineNotifier.value = online;
    }
  }
}
