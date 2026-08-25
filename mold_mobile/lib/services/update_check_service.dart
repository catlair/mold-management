/// 更新检查：拉取 CF 反代后的移动端更新清单（mobile.json），比对版本并返回下载信息。
/// PWA 无需调用（Service Worker 缓存破冰已自动更新）；APK 在「更多页-关于」手动触发。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

/// 更新清单：经 CF Worker 反代（cy.thefish.icu/updates/*）拉取 Supabase Storage
/// 公开 bucket mold-updates。JSON 每次回源（no-cache），exe/apk 边缘缓存 immutable。
const String kMobileUpdateManifestUrl = 'https://cy.thefish.icu/updates/mobile.json';

/// 移动端更新信息。
class MobileUpdateInfo {
  final String version; // 远端最新版本号，如 0.2.1
  final String apkUrl; // APK 下载地址
  final String notes; // 更新说明（可为空）

  const MobileUpdateInfo({
    required this.version,
    required this.apkUrl,
    required this.notes,
  });
}

/// 语义化版本比较：a > b 返回正数，a < b 返回负数，相等返回 0。
/// 兼容形如 `0.2.0`、`0.2.0-a1b2c3` 的版本（忽略 build/hash 段）。
int compareVersions(String a, String b) {
  final as = a.split('-')[0].split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final bs = b.split('-')[0].split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final len = as.length > bs.length ? as.length : bs.length;
  for (var i = 0; i < len; i++) {
    final av = i < as.length ? as[i] : 0;
    final bv = i < bs.length ? bs[i] : 0;
    if (av != bv) return av - bv;
  }
  return 0;
}

/// 检查最新版本信息。网络失败 / 解析失败 / 无更新清单均返回 null（不抛异常）。
/// [currentVersion] 传 `kAppVersion`（可能形如 `0.2.0-abc1234`）。
Future<MobileUpdateInfo?> fetchLatestUpdate({String? currentVersion}) async {
  try {
    final resp = await http
        .get(Uri.parse(kMobileUpdateManifestUrl))
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return null;
    final json = jsonDecode(utf8.decode(resp.bodyBytes));
    if (json is! Map<String, dynamic>) return null;
    final version = json['version']?.toString();
    final apkUrl = json['apkUrl']?.toString();
    if (version == null || version.isEmpty || apkUrl == null || apkUrl.isEmpty) {
      return null;
    }
    return MobileUpdateInfo(
      version: version,
      apkUrl: apkUrl,
      notes: json['notes']?.toString() ?? '',
    );
  } catch (_) {
    return null;
  }
}

/// 移动端最新安装包下载信息：供「更多」页登录后展示「下载移动端 APK」入口。
class ApkDownloadInfo {
  final String version; // 最新版本号
  final String apkUrl; // APK 直链
  final String notes; // 更新说明

  const ApkDownloadInfo({
    required this.version,
    required this.apkUrl,
    required this.notes,
  });
}

/// 拉取移动端最新 APK 下载信息。失败 / 清单缺失返回 null（不抛异常）。
Future<ApkDownloadInfo?> fetchApkDownload() async {
  try {
    final resp = await http
        .get(Uri.parse(kMobileUpdateManifestUrl))
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return null;
    final json = jsonDecode(utf8.decode(resp.bodyBytes));
    if (json is! Map<String, dynamic>) return null;
    final version = json['version']?.toString();
    final apkUrl = json['apkUrl']?.toString();
    if (version == null || version.isEmpty || apkUrl == null || apkUrl.isEmpty) {
      return null;
    }
    return ApkDownloadInfo(
      version: version,
      apkUrl: apkUrl,
      notes: json['notes']?.toString() ?? '',
    );
  } catch (_) {
    return null;
  }
}

/// 桌面端最新安装包下载信息：供 PWA「获取安装包」入口下载 Windows 桌面客户端。
class ExeDownloadInfo {
  final String version; // 最新版本号
  final String exeUrl; // 桌面端 exe 直链
  final String notes; // 更新说明

  const ExeDownloadInfo({
    required this.version,
    required this.exeUrl,
    required this.notes,
  });
}

/// 拉取桌面端最新 exe 下载信息（来自 update.json 的 platforms.windows-x86_64.url）。
/// 失败 / 清单缺失返回 null（不抛异常）。
Future<ExeDownloadInfo?> fetchExeDownload() async {
  try {
    final resp = await http
        .get(Uri.parse('https://cy.thefish.icu/updates/update.json'))
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return null;
    final json = jsonDecode(utf8.decode(resp.bodyBytes));
    if (json is! Map<String, dynamic>) return null;
    final version = json['version']?.toString();
    final platforms = json['platforms'];
    final win = platforms is Map ? platforms['windows-x86_64'] : null;
    final exeUrl = win is Map ? win['url']?.toString() : null;
    if (version == null ||
        version.isEmpty ||
        exeUrl == null ||
        exeUrl.isEmpty) {
      return null;
    }
    return ExeDownloadInfo(
      version: version,
      exeUrl: exeUrl,
      notes: json['notes']?.toString() ?? '',
    );
  } catch (_) {
    return null;
  }
}
