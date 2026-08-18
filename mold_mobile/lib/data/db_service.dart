/// 数据层条件导出入口。
///
/// 同一套 DbService 接口，两个平台实现：
///   - io 平台（Android/iOS/桌面）：db_service_io.dart（sqflite 本地 SQLite）
///   - Web 平台（PWA）：db_service_web.dart（sembast_web + IndexedDB 只读缓存）
///
/// 业务调用方统一 `import 'data/db_service.dart'`，零改动。
library;

export 'db_service_io.dart'
    if (dart.library.js_interop) 'db_service_web.dart';
