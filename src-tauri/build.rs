/// 编译时从环境变量注入内置 Supabase 配置（内部版本，key 不提交 GitHub）。
/// 打包命令需设置 SUPABASE_URL / SUPABASE_SECRET_KEY（可引用项目根 .dev）。
/// 未设置时注入空串，主 crate 用 option_env! 读取后回退。
fn inject_env(key: &str) {
    // 显式声明 env 变化时重跑：tauri_build 会输出自己的 rerun-if 指令，
    // 一旦存在任何 rerun-if，cargo 就不再因源码变化默认重跑 build.rs，
    // rustc-env 注入会停留在旧值（曾导致密钥更新后不生效）。
    println!("cargo:rerun-if-env-changed={}", key);
    let value = std::env::var(key).unwrap_or_default();
    println!("cargo:rustc-env={}={}", key, value);
}

fn main() {
    inject_env("SUPABASE_URL");
    inject_env("SUPABASE_SECRET_KEY");
    // 内部版本安全模式：publishable key + Auth 固定账号（authenticated 角色，受 RLS 约束）
    inject_env("SUPABASE_PUBLISHABLE_KEY");
    inject_env("SUPABASE_AUTH_EMAIL");
    inject_env("SUPABASE_AUTH_PASSWORD");
    tauri_build::build()
}
