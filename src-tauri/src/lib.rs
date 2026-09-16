mod agent;
mod attachments;
mod backup;
mod data_package;
mod db;
mod excel;
mod log;
mod outbox;
mod secret_store;
mod storage;
mod supabase;
mod app_config;
mod records;
mod excel_io;
mod backup_mgr;
mod agent_exec;
mod agent_cmds;
mod sync_cmds;
mod webdav_sync;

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

    let auto_upload_on_start = config.webdav.auto_upload_on_start;
    // Supabase 双写。内部版本：编译期内置配置带 Auth 固定账号时始终优先——
    // 以 publishable key 登录走 authenticated 角色（受 RLS 约束），并替换掉
    // 历史配置里可能残留的 service key（旁路 RLS，泄露即全库可写）。
    // 开源构建无内置配置，维持「用户未配置时才启用内置」的回退逻辑。
    let mut supabase_cfg = config.supabase.clone();
    {
        let builtin = supabase::builtin_default_config();
        if !builtin.auth_email.is_empty() && builtin.is_configured() {
            if supabase_cfg != builtin {
                supabase_cfg = builtin.clone();
                config.supabase = supabase_cfg.clone();
                if let Err(error) = app_config::save_config(&config_path, &config) {
                    eprintln!("保存内置 Supabase 配置失败: {}", error);
                }
            }
            eprintln!("[Supabase] 使用编译期内置配置（publishable key + Auth 登录）");
        } else if !supabase_cfg.is_configured() && builtin.is_configured() {
            supabase_cfg = builtin;
            config.supabase = supabase_cfg.clone();
            if let Err(error) = app_config::save_config(&config_path, &config) {
                eprintln!("保存内置 Supabase 配置失败: {}", error);
            }
            eprintln!("[Supabase] 使用编译期内置配置（内部版本）");
        }
    }
    // 登录会话持久化文件与配置文件同目录（重启后自动恢复登录态）。
    let session_path = config_path
        .parent()
        .map(|p| p.join("supabase_session.json"))
        .unwrap_or_else(|| std::env::current_dir().unwrap_or_default().join("supabase_session.json"));
    let supabase_client = supabase::SupabaseClient::new(supabase_cfg.clone(), Some(session_path));
    supabase::init_global(supabase_client.clone());
    // 操作日志身份上下文：设备 ID 存 config 同目录（per-machine），云端写入用 Supabase。
    {
        let cfg_dir = config_path
            .parent()
            .map(|p| p.to_path_buf())
            .unwrap_or_else(|| std::env::current_dir().unwrap_or_default());
        log::init_context(cfg_dir, Some(supabase_client.clone()));
    }
    // 启动时重放上次云端推送失败的变更（outbox）。未登录（员工账号未登录）时跳过，
    // 待用户登录后由前端触发一次补推与拉取。离线模式下同样跳过（只入队不发送）。
    app_config::set_offline_mode_enabled(config.offline_mode);
    if config.offline_mode {
        eprintln!("离线模式已开启：跳过云端待推送队列重放（关闭离线模式后自动补推）");
    } else if !supabase_client.is_logged_in() {
        eprintln!("未登录，跳过云端待推送队列重放（登录后自动补推）");
    } else if let Err(error) = outbox::retry_all(&data_path) {
        eprintln!("重放云端待推送变更失败: {}", error);
    } else if let Ok(conn) = db::connect(&data_path) {
        let pending = outbox::pending_count(&conn);
        if pending > 0 {
            eprintln!("仍有 {} 条云端待推送变更未成功（网络不可用或云端拒绝）", pending);
        }
    }
    let app_state = app_config::AppState {
        file_path: Mutex::new(data_path),
        config: Mutex::new(config),
        config_path: Mutex::new(config_path),
        webdav_operation: Mutex::new(()),
        supabase_client,
    };

    // 前端热更（OTA）两步集成：install 先替换 asset provider（消耗 context 前），init 最先注册。
    // 纯前端改动经 mold-updates/pc-hot-update/ 热更包分发，无需重装安装包。
    let mut context = tauri::generate_context!();
    let hot_update = tauri_plugin_hot_update::install(&mut context);

    tauri::Builder::default()
        .plugin(tauri_plugin_hot_update::init(hot_update))
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_fs::init())
        .plugin(tauri_plugin_updater::Builder::new().build())
        .manage(app_state)
        .invoke_handler(tauri::generate_handler![
            set_window_theme_icon,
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
            agent_cmds::compare_excel,
            agent_cmds::agent_analyze_excel,
            agent_cmds::get_agent_config,
            agent_cmds::set_agent_config,
            agent_cmds::agent_chat,
            agent_exec::apply_agent_change,
            agent_exec::apply_agent_changes,
            agent_cmds::get_agent_knowledge,
            agent_cmds::add_agent_knowledge,
            agent_cmds::remove_agent_knowledge,
            agent_cmds::remove_agent_knowledge_entry,
            agent_cmds::get_agent_conversation,
            agent_cmds::append_agent_conversation,
            agent_cmds::clear_agent_conversation,
            records::list_screw_attachments,
            records::get_screw_attachment_counts,
            records::import_screw_attachment,
            records::read_screw_attachment,
            records::get_screw_attachment_path,
            records::read_screw_attachment_raw,
            records::list_box_label_presets,
            records::save_box_label_preset,
            records::delete_box_label_preset,
            records::update_screw_attachment,
            records::delete_screw_attachment,
            sync_cmds::get_webdav_config,
            sync_cmds::set_webdav_config,
            sync_cmds::test_webdav_connection,
            sync_cmds::get_webdav_status,
            sync_cmds::upload_webdav_now,
            sync_cmds::download_webdav_now,
            sync_cmds::get_supabase_config,
            sync_cmds::set_supabase_config,
            sync_cmds::test_supabase_connection,
            sync_cmds::pull_supabase_now,
            sync_cmds::retry_sync_outbox,
            sync_cmds::get_sync_outbox_status,
            sync_cmds::login_supabase,
            sync_cmds::get_supabase_session,
            sync_cmds::logout_supabase,
        ])
        .build(context)
        .expect("error while building tauri application")
        .run(move |app_handle, event| {
            if let tauri::RunEvent::Ready = event {
                if auto_upload_on_start {
                    let app = app_handle.clone();
                    tauri::async_runtime::spawn_blocking(move || {
                        if let Some(state) = app.try_state::<AppState>() {
                            if let Err(error) = sync_cmds::upload_webdav_snapshot(&state, false) {
                                eprintln!("启动 WebDAV 同步失败: {}", error);
                            }
                        }
                    });
                }
                // 桌面端为主端：启动即从云端拉取最新数据（先补推本地改动，确认无
                // 未同步内容后才整表拉取，避免覆盖丢失）。与 WebDAV 上传错开。
                {
                    let app = app_handle.clone();
                    std::thread::spawn(move || {
                        std::thread::sleep(std::time::Duration::from_secs(2));
                        if let Some(state) = app.try_state::<AppState>() {
                            let fp = state.file_path.lock().unwrap().clone();
                            sync_cmds::auto_pull_supabase(&app, &fp);
                        }
                    });
                }
            }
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
                    if config.webdav.auto_upload_on_exit {
                        if let Err(error) = sync_cmds::upload_webdav_snapshot(&state, false) {
                            eprintln!("退出 WebDAV 同步失败: {}", error);
                        }
                    }
                }
            }
        });
}

// [embed-force] 2026-08-09 re-embed dist
