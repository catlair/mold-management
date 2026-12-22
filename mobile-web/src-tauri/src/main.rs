// 桌面调试入口（`tauri dev`）：以桌面 WebView 窗口预览移动 UI，
// 正式移动构建（android/ios）走 lib.rs 的 mobile_entry_point，不经过本文件。
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    mold_mobile_lib::run()
}
