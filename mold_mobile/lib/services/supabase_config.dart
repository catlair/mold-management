/// Supabase 配置（仅提供给内部员工，配置经构建参数注入，不硬编码在源码）。
///
/// 为避免 key 明文出现在仓库/源码，通过 `--dart-define` 在构建时注入：
///   flutter build apk --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...
/// 源码中不出现任何真实 key，仅引用编译期常量。
library;

import 'supabase_client.dart';

/// 内置 Supabase 项目地址（构建时经 --dart-define 注入）。
const String kBuiltInSupabaseUrl = String.fromEnvironment('SUPABASE_URL');

/// 内置 Supabase 访问密钥（构建时经 --dart-define 注入）。
const String kBuiltInSupabaseKey = String.fromEnvironment('SUPABASE_KEY');

/// 是否已通过构建参数注入配置。
bool get supabaseConfigured =>
    kBuiltInSupabaseUrl.isNotEmpty && kBuiltInSupabaseKey.isNotEmpty;

/// 内置凭据（安装即用）。
SupabaseCredential get builtInSupabaseCredential => const SupabaseCredential(
    url: kBuiltInSupabaseUrl, secretKey: kBuiltInSupabaseKey);

/// 内置 Supabase 客户端（安装即用）。
SupabaseClient builtInSupabaseClient() =>
    SupabaseClient(builtInSupabaseCredential);
