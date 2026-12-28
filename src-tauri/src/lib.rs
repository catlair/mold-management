mod attachments;
mod sample_images;
mod backup;
mod data_package;
mod db;
mod excel;
mod log;
mod storage;
mod app_config;
mod records;
mod excel_io;
mod backup_mgr;

use std::path::Path;
use std::sync::Mutex;
use tauri::Manager;

use app_config::AppState;
/// 根据主题切换窗口图标（标题栏/任务栏）：深色模式用深底亮螺丝变体，浅色用原版。
#[tauri::command]
fn set_window_theme_icon(window: tauri::WebviewWindow, dark: bool) -> Result<(), String> {
    let bytes: &[u8] = if dark {
        include_bytes!("../icons/icon-dark.png")
    } else {
        include_bytes!("../icons/128x128.png")
    };
    let icon = tauri::image::Image::from_bytes(bytes).map_err(|e| format!("解码图标失败: {}", e))?;
    window
        .set_icon(icon)
        .map_err(|e| format!("设置窗口图标失败: {}", e))
}

/// 打印当前 webview 内容（macOS WKWebView 不支持 window.print()，走原生 NSPrintOperation）。
#[tauri::command]
fn print_current_webview(window: tauri::WebviewWindow) -> Result<(), String> {
    window
        .print()
        .map_err(|e| format!("打开打印对话框失败: {}", e))
}

/// 用独立窗口加载打印 HTML 并调起原生打印（macOS 下 BoxLabel 等隐藏 iframe 打印用）。
#[tauri::command]
fn print_html_window(app: tauri::AppHandle, html: String) -> Result<(), String> {
    use base64::Engine;
    let label = format!("print-{}", uuid::Uuid::new_v4().simple());
    let b64 = base64::engine::general_purpose::STANDARD.encode(html.as_bytes());
    let url: tauri::Url = format!("data:text/html;charset=utf-8;base64,{}", b64)
        .parse()
        .map_err(|e| format!("构造打印页面失败: {}", e))?;
    tauri::WebviewWindowBuilder::new(&app, &label, tauri::WebviewUrl::External(url))
        .title("打印预览")
        .inner_size(900.0, 700.0)
        .on_page_load(|window, payload| {
            if payload.event() == tauri::webview::PageLoadEvent::Finished {
                if let Err(error) = window.print() {
                    eprintln!("打开打印对话框失败: {}", error);
                }
            }
        })
        .build()
        .map_err(|e| format!("创建打印窗口失败: {}", e))?;
    Ok(())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let config_path = app_config::get_config_path();
    app_config::migrate_legacy_config(&config_path);
    let mut config = app_config::load_config(&config_path);

    let initial_path = config
        .file_path
        .clone()
        .filter(|p| !p.is_empty() && Path::new(p).exists())
        .unwrap_or_else(|| excel::get_default_file_path());

    // SQLite 存储初始化：旧 .xlsx 数据文件一次性迁移到数据库，之后一律使用 .db。
    let is_legacy_xlsx = Path::new(&initial_path)
        .extension()
        .and_then(|value| value.to_str())
        .is_some_and(|ext| ext.eq_ignore_ascii_case("xlsx"));
    let data_path = if is_legacy_xlsx {
        let legacy_xlsx = initial_path.clone();
        let db_path = Path::new(&legacy_xlsx)
            .with_extension("db")
            .to_string_lossy()
            .to_string();
        match db::connect(&db_path) {
            Ok(conn) => {
                if let Err(error) = db::init_schema(&conn) {
                    eprintln!("初始化数据库结构失败: {}", error);
                }
                if let Err(error) = db::migrate_from_xlsx(&conn, &legacy_xlsx) {
                    eprintln!("迁移旧 Excel 数据失败: {}", error);
                }
                if let Err(error) = db::migrate_legacy_ids(&conn) {
                    eprintln!("迁移旧 ID 格式失败: {}", error);
                }
                drop(conn);
            }
            Err(error) => eprintln!("打开数据库失败: {}", error),
        }
        config.file_path = Some(db_path.clone());
        if let Err(error) = app_config::save_config(&config_path, &config) {
            eprintln!("保存数据文件配置失败: {}", error);
        }
        db_path
    } else {
        match db::connect(&initial_path) {
            Ok(conn) => {
                if let Err(error) = db::init_schema(&conn) {
                    eprintln!("初始化数据库结构失败: {}", error);
                }
                let legacy_xlsx = Path::new(&initial_path)
                    .with_extension("xlsx")
                    .to_string_lossy()
                    .to_string();
                if Path::new(&legacy_xlsx).is_file() {
                    if let Err(error) = db::migrate_from_xlsx(&conn, &legacy_xlsx) {
                        eprintln!("迁移旧 Excel 数据失败: {}", error);
                    }
                }
                if let Err(error) = db::migrate_legacy_ids(&conn) {
                    eprintln!("迁移旧 ID 格式失败: {}", error);
                }
                drop(conn);
            }
            Err(error) => eprintln!("打开数据库失败: {}", error),
        }
        initial_path
    };

    // 规范化：消除默认回退路径（debug 下 current_dir/../data）中的 `..` 段，保证显示与存储均为干净绝对路径。
    let data_path = app_config::normalized_string(Path::new(&data_path));

    // 启动时备份
    let backup_dir = backup_mgr::get_backup_dir_for_file(&data_path, &config);
    if let Err(error) = backup_mgr::do_backup(&data_path, &backup_dir, "应用启动") {
        eprintln!("启动备份失败: {}", error);
    }
    if let Err(error) = backup_mgr::cleanup_old_backups(&backup_dir, config.backup_count) {
        eprintln!("清理启动备份失败: {}", error);
    }

    // 操作日志身份上下文：设备 ID 存 config 同目录（per-machine）。纯本地，无云端写入。
    {
        let cfg_dir = config_path
            .parent()
            .map(|p| p.to_path_buf())
            .unwrap_or_else(|| std::env::current_dir().unwrap_or_default());
        log::init_context(cfg_dir);
    }
    let app_state = app_config::AppState {
        file_path: Mutex::new(data_path),
        config: Mutex::new(config),
        config_path: Mutex::new(config_path),
    };

    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_fs::init())
        .manage(app_state)
        .invoke_handler(tauri::generate_handler![
            set_window_theme_icon,
            print_current_webview,
            print_html_window,
            records::get_all_records,
            records::get_record,
            records::add_record,
            records::update_record,
            records::delete_record,
            records::get_operation_logs,
            records::clear_operation_logs,
            records::log_operation,
            excel_io::export_data,
            excel_io::import_data,
            excel_io::export_excel_group,
            excel_io::export_all_excel_zip,
            excel_io::list_excel_sheets,
            excel_io::import_excel_sheets,
            excel_io::export_data_package,
            excel_io::import_data_package,
            excel_io::export_box_label,
            excel_io::get_file_path_cmd,
            excel_io::set_file_path,
            records::calculate_stock,
            backup_mgr::backup_data,
            backup_mgr::get_backup_config,
            backup_mgr::set_backup_config,
            backup_mgr::list_backups,
            backup_mgr::toggle_backup_lock,
            backup_mgr::restore_backup,
            records::get_allow_delete,
            records::set_allow_delete,
            records::get_offline_mode,
            records::set_offline_mode,
            records::get_die_machine_types,
            records::set_die_machine_types,
            records::get_punch_specs,
            records::set_punch_specs,
            records::get_box_label_presets,
            records::set_box_label_presets,
            records::get_box_label_form,
            records::set_box_label_form,
            records::get_pack_label_form,
            records::set_pack_label_form,
            records::get_company_info,
            records::set_company_info,
            records::list_screw_attachments,
            records::get_screw_attachment_counts,
            records::import_screw_attachment,
            records::read_screw_attachment,
            records::get_screw_attachment_path,
            records::read_screw_attachment_raw,
            records::update_screw_attachment,
            records::delete_screw_attachment,
            records::set_screw_sample_image,
            records::get_screw_sample_image,
            records::list_screw_sample_images,
            records::delete_screw_sample_image,
        ])
        .build(tauri::generate_context!())
        .expect("error while building tauri application")
        .run(move |app_handle, event| {
            if let tauri::RunEvent::Exit = event {
                if let Some(state) = app_handle.try_state::<AppState>() {
                    let fp = state.file_path.lock().unwrap().clone();
                    let config = state.config.lock().unwrap().clone();
                    // 退出前收敛 WAL，避免 -wal 文件残留膨胀。
                    db::wal_checkpoint(&fp);
                    let backup_dir = backup_mgr::get_backup_dir_for_file(&fp, &config);
                    if let Err(error) = backup_mgr::do_backup(&fp, &backup_dir, "应用退出") {
                        eprintln!("退出备份失败: {}", error);
                    }
                    if let Err(error) = backup_mgr::cleanup_old_backups(&backup_dir, config.backup_count) {
                        eprintln!("清理退出备份失败: {}", error);
                    }
                }
            }
        });
}

// [embed-force] 2026-08-09 re-embed dist
