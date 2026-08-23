/// Supabase 配置（仅提供给内部员工，配置经构建参数注入，不硬编码在源码）。
///
/// 为避免 key 明文出现在仓库/源码，通过 `--dart-define` 在构建时注入：
///   flutter build apk --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
///   flutter build web --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
/// 源码中不出现任何真实 key，仅引用编译期常量。
library;

import 'supabase_client.dart';

/// 内置 Supabase 项目地址（构建时经 --dart-define 注入）。
const String kBuiltInSupabaseUrl = String.fromEnvironment('SUPABASE_URL');

/// 内置 Supabase anon key（APK/PWA 全平台：构建时经 --dart-define 注入 publishable key）。
const String kBuiltInSupabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

/// 是否已通过构建参数注入配置。
/// 全平台（APK/PWA）统一用 anon key（SUPABASE_ANON_KEY）。
bool get supabaseConfigured =>
    kBuiltInSupabaseUrl.isNotEmpty && kBuiltInSupabaseAnonKey.isNotEmpty;

/// 内置凭据（安装即用）。
SupabaseCredential get builtInSupabaseCredential => const SupabaseCredential(
    url: kBuiltInSupabaseUrl, secretKey: kBuiltInSupabaseAnonKey);

/// 内置 Supabase 客户端（安装即用）。
SupabaseClient builtInSupabaseClient() =>
    SupabaseClient(builtInSupabaseCredential);
