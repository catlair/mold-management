// 移动端壳：UI 直接复用 mobile-web 的 Vue 应用（Supabase 直连 + IndexedDB 离线优先），
// 数据层不经过 Rust 命令。已注册插件：
//   - hot-update：前端热更（OTA）——manifest minisign 签名校验、坏包回滚，下次冷启动生效。
//     前端改动只需发热更包（scripts/publish-hot-update.ps1），无需重新出 APK。
//   - opener：拉起系统浏览器（附件更新下载等场景备用）。
// 注意：hot-update 必须两步集成（install 消耗 context 前替换 asset provider，init 最先注册）。
#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let mut context = tauri::generate_context!();
    let hot_update = tauri_plugin_hot_update::install(&mut context);
    tauri::Builder::default()
        .plugin(tauri_plugin_hot_update::init(hot_update))
        .plugin(tauri_plugin_opener::init())
        .run(context)
        .expect("error while running tauri application");
}
