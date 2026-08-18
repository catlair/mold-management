/// PWA 安装服务（Web 平台）：监听浏览器 beforeinstallprompt 事件，
/// 暴露"安装到桌面"入口。安装完成或不可用时通过 [Stream] 通知 UI 刷新。
///
/// 浏览器侧钩子（window.__pwaCanInstall / window.__pwaPrompt）由
/// `web/custom_bootstrap.js` 提供：捕获 beforeinstallprompt 时设 canInstall=true，
/// 提供 prompt() 调浏览器的安装对话框。
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart' show debugPrint;

@JS('window.__pwaCanInstall')
external JSBoolean get _pwaCanInstallJS;

@JS('window.__pwaPrompt')
external JSPromise<JSBoolean> _pwaPromptJS();

class PwaInstallService {
  PwaInstallService._() {
    // 定时轮询 window.__pwaCanInstall：浏览器触发 beforeinstallprompt 后，
    // custom_bootstrap.js 会同步设这个标志；这里定时拉取并通过 Stream 广播。
    // （Flutter Web 端监听 window 事件需要 dart:js_interop 的事件目标，
    // 用轮询足够轻量，且只在 Web 端运行，1s 一次可接受。）
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final v = _readCanInstall();
      if (v != _lastValue) {
        _lastValue = v;
        _controller.add(v);
      }
    });
  }

  static final PwaInstallService instance = PwaInstallService._();

  final StreamController<bool> _controller = StreamController<bool>.broadcast();
  Timer? _timer;
  bool _lastValue = false;

  bool _readCanInstall() {
    try {
      return _pwaCanInstallJS.toDart;
    } catch (e) {
      debugPrint('[PwaInstallService] 读 __pwaCanInstall 失败: $e');
      return false;
    }
  }

  /// 当前浏览器是否提供 PWA 安装入口。
  bool get canInstall => _readCanInstall();

  /// 状态变化流（UI 监听刷新"安装"按钮的显隐）。
  Stream<bool> get changes => _controller.stream;

  /// 触发浏览器原生的 PWA 安装对话框。
  /// 返回 true 表示用户接受了安装，false 表示拒绝或不可用。
  Future<bool> promptInstall() async {
    try {
      final r = await _pwaPromptJS().toDart;
      return r.toDart;
    } catch (e) {
      debugPrint('[PwaInstallService] promptInstall 失败: $e');
      return false;
    }
  }

  void dispose() {
    _timer?.cancel();
    _controller.close();
  }
}
