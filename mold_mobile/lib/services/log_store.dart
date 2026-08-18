/// 日志存储抽象：条件导出入口。
///   - io 平台：log_store_io.dart（写文件 app_errors.log / error.log）
///   - Web 平台：log_store_web.dart（写 shared_preferences / localStorage）
/// 对外统一 LogStore 接口（write/readAll/clear），AppLog/ErrorLog 共用。
library;

export 'log_store_io.dart'
    if (dart.library.js_interop) 'log_store_web.dart';
