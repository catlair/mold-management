/// 编译时从环境变量注入内置 Supabase 配置（内部版本，key 不提交 GitHub）。
/// 打包命令需设置 SUPABASE_URL / SUPABASE_SECRET_KEY（可引用项目根 .dev）。
/// 未设置时注入空串，主 crate 用 option_env! 读取后回退。
fn inject_env(key: &str) {
    let value = std::env::var(key).unwrap_or_default();
    println!("cargo:rustc-env={}={}", key, value);
}

fn main() {
    inject_env("SUPABASE_URL");
    inject_env("SUPABASE_SECRET_KEY");
    tauri_build::build()
}
