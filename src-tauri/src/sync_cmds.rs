//! WebDAV / Supabase 云同步与 outbox 相关 Tauri 命令。
use chrono::Local;
use serde_json::{json, Value};
use std::path::Path;
use tauri::{Emitter, Manager, State};

use crate::app_config::{self, AppState, Config, AgentProfile};
use crate::attachments;
use crate::{backup_mgr, data_package, db, excel, outbox, secret_store, supabase, webdav_sync};

/// 拉取云端附件元数据并合并进本地索引（PWA/其他端上传的附件借此出现在本地列表；
/// 二进制在首次打开时懒下载）。失败只记日志，不影响业务表同步。
fn sync_attachment_metas(file_path: &str, client: &supabase::SupabaseClient) {
    match client.pull_attachment_metas() {
        Ok(metas) => match attachments::merge_cloud_meta(file_path, &metas) {
            Ok((added, updated, removed)) => {
                if added + updated + removed > 0 {
                    eprintln!(
                        "[附件] 云端元数据合并：新增 {}，更新 {}，删除 {}",
                        added, updated, removed
                    );
                }
            }
            Err(e) => eprintln!("[附件] 云端元数据合并失败: {}", e),
        },
        Err(e) => eprintln!("[附件] 拉取云端元数据失败: {}", e),
    }
}

#[tauri::command]
pub(crate) fn get_webdav_config(state: State<AppState>) -> Result<Value, String> {
    let config = state.config.lock().map_err(|e| e.to_string())?.clone();
    let credentials = app_config::resolved_webdav_credentials(&config).ok();
    let username_masked = credentials
        .as_ref()
        .map(|value| app_config::mask_username(&value.username))
        .unwrap_or_default();
    let url = if config.webdav.url.is_empty() {
        credentials
            .as_ref()
            .map(|value| value.url.clone())
            .unwrap_or_default()
    } else {
        config.webdav.url.clone()
    };
    let remote_path = if config.webdav.remote_path.is_empty() {
        credentials
            .as_ref()
            .map(|value| value.remote_path.clone())
            .unwrap_or_else(webdav_sync::default_remote_path)
    } else {
        config.webdav.remote_path.clone()
    };
    let native_credentials_configured = secret_store::exists(secret_store::WEBDAV_CREDENTIALS)
        || (cfg!(windows)
            && !config.webdav.username_encrypted.is_empty()
            && !config.webdav.password_encrypted.is_empty());
    Ok(json!({
        "url": url,
        "remotePath": remote_path,
        "usernameMasked": username_masked,
        "credentialsConfigured": credentials.is_some(),
        "credentialStore": secret_store::platform_store_name(),
        "usingDevelopmentConfig": !native_credentials_configured && credentials.is_some(),
        "autoUploadOnStart": config.webdav.auto_upload_on_start,
        "autoUploadOnExit": config.webdav.auto_upload_on_exit,
        "lastEtag": config.webdav.last_etag,
        "lastUploadedAt": config.webdav.last_uploaded_at,
        "lastDownloadedAt": config.webdav.last_downloaded_at,
    }))
}


#[tauri::command]
pub(crate) fn set_webdav_config(
    state: State<AppState>,
    url: String,
    remote_path: String,
    username: Option<String>,
    password: Option<String>,
    auto_upload_on_start: bool,
    auto_upload_on_exit: bool,
) -> Result<Value, String> {
    webdav_sync::validate_settings(&url, &remote_path)?;
    let _operation = state
        .webdav_operation
        .lock()
        .map_err(|e| format!("WebDAV 同步操作锁定失败: {}", e))?;
    let mut next = state.config.lock().map_err(|e| e.to_string())?.clone();
    let username = username
        .map(|value| value.trim().to_string())
        .filter(|value| !value.is_empty());
    let password = password.filter(|value| !value.is_empty());
    if username.is_some() != password.is_some() {
        return Err("更新 WebDAV 凭据时必须同时填写账户和应用密码".to_string());
    }
    if let (Some(username), Some(password)) = (username, password) {
        let stored = serde_json::to_string(&json!({ "username": username, "password": password }))
            .map_err(|e| format!("生成 WebDAV 凭据失败: {}", e))?;
        secret_store::set(secret_store::WEBDAV_CREDENTIALS, &stored)?;
        next.webdav.username_encrypted.clear();
        next.webdav.password_encrypted.clear();
        next.webdav.last_etag = None;
    } else if !secret_store::exists(secret_store::WEBDAV_CREDENTIALS)
        && (next.webdav.username_encrypted.is_empty() || next.webdav.password_encrypted.is_empty())
        && webdav_sync::development_credentials().is_none()
    {
        return Err("首次配置 WebDAV 时必须填写账户和应用密码".to_string());
    }
    let normalized_url = url.trim().to_string();
    let normalized_remote_path = remote_path.trim().trim_start_matches('/').to_string();
    if next.webdav.url != normalized_url || next.webdav.remote_path != normalized_remote_path {
        next.webdav.last_etag = None;
    }
    next.webdav.url = normalized_url;
    next.webdav.remote_path = normalized_remote_path;
    next.webdav.auto_upload_on_start = auto_upload_on_start;
    next.webdav.auto_upload_on_exit = auto_upload_on_exit;
    app_config::persist_config(&state, next)?;
    Ok(json!({ "success": true }))
}


#[tauri::command]
pub(crate) async fn test_webdav_connection(state: State<'_, AppState>) -> Result<Value, String> {
    let config = state.config.lock().map_err(|e| e.to_string())?.clone();
    let credentials = app_config::resolved_webdav_credentials(&config)?;
    tauri::async_runtime::spawn_blocking(move || {
        serde_json::to_value(webdav_sync::test_connection(&credentials)?)
            .map_err(|e| format!("序列化 WebDAV 状态失败: {}", e))
    })
    .await
    .map_err(|e| format!("执行 WebDAV 连接测试失败: {}", e))?
}


#[tauri::command]
pub(crate) async fn get_webdav_status(state: State<'_, AppState>) -> Result<Value, String> {
    let config = state.config.lock().map_err(|e| e.to_string())?.clone();
    let credentials = app_config::resolved_webdav_credentials(&config)?;
    tauri::async_runtime::spawn_blocking(move || {
        serde_json::to_value(webdav_sync::remote_status(&credentials)?)
            .map_err(|e| format!("序列化 WebDAV 状态失败: {}", e))
    })
    .await
    .map_err(|e| format!("查询 WebDAV 远端状态失败: {}", e))?
}


pub(crate) fn upload_webdav_snapshot(app_state: &AppState, force_overwrite: bool) -> Result<Value, String> {
    let _operation = app_state
        .webdav_operation
        .lock()
        .map_err(|e| format!("WebDAV 同步操作锁定失败: {}", e))?;
    let file_path = app_state
        .file_path
        .lock()
        .map_err(|e| e.to_string())?
        .clone();
    let config = app_state.config.lock().map_err(|e| e.to_string())?.clone();
    let credentials = app_config::resolved_webdav_credentials(&config)?;
    // 注意：AI 配置档案不含 API Key（Key 存于系统凭据库，按 profile.id 读取），可安全随 config 同步；
    // API Key 永不进入 WebDAV 远端，各电脑需自行配置各自 Key。
    let agent_profiles: Vec<Value> = config
        .agent
        .profiles
        .iter()
        .map(|profile| serde_json::to_value(profile).unwrap_or(Value::Null))
        .collect();
    let config_component = serde_json::to_vec_pretty(&json!({
        "format": "mold-management-portable-config",
        "version": 2,
        "allowDelete": config.allow_delete,
        "dieMachineTypes": config.die_machine_types,
        "punchSpecs": config.punch_specs,
        // v2：AI 跨会话记忆（最近 30 条问答摘要），随 WebDAV 同步实现"一台电脑学会、多台电脑都会"
        "agentMemory": config.agent_memory,
        // v2：AI 服务配置档案（不含 API Key），跨电脑保持一致的服务商/模型/端点选择
        "agentConfig": {
            "profiles": agent_profiles,
            "active": config.agent.active,
        },
        // v2：AI 知识库条目（主人确认沉淀的业务知识），跨电脑生效
        "agentKnowledge": config.agent_knowledge,
    }))
    .map_err(|e| format!("生成 WebDAV 配置组件失败: {}", e))?;
    let document_content_id = db::content_sha256(&file_path)?;
    let document_component = data_package::export_document_snapshot(&file_path)?;
    let attachments_component = data_package::export_attachments_package(&file_path)?;
    let result = webdav_sync::upload(
        &credentials,
        vec![
            webdav_sync::UploadComponent {
                kind: webdav_sync::RemoteComponent::Config,
                data: config_component,
                content_id: None,
            },
            webdav_sync::UploadComponent {
                kind: webdav_sync::RemoteComponent::Document,
                data: document_component,
                content_id: Some(document_content_id),
            },
            webdav_sync::UploadComponent {
                kind: webdav_sync::RemoteComponent::Attachments,
                data: attachments_component,
                content_id: None,
            },
        ],
        config.webdav.last_etag.as_deref(),
        force_overwrite,
    )?;
    let mut next = config;
    next.webdav.last_etag = Some(
        result
            .etag
            .clone()
            .unwrap_or_else(|| "__NO_ETAG__".to_string()),
    );
    next.webdav.last_uploaded_at = Some(result.uploaded_at.clone());
    app_config::persist_config(app_state, next)?;
    serde_json::to_value(result).map_err(|e| format!("序列化 WebDAV 上传结果失败: {}", e))
}


#[tauri::command]
pub(crate) async fn upload_webdav_now(app: tauri::AppHandle, force_overwrite: bool) -> Result<Value, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<AppState>();
        upload_webdav_snapshot(&state, force_overwrite)
    })
    .await
    .map_err(|e| format!("执行 WebDAV 上传失败: {}", e))?
}


#[tauri::command]
pub(crate) async fn download_webdav_now(app: tauri::AppHandle) -> Result<Value, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<AppState>();
        let _operation = state
            .webdav_operation
            .lock()
            .map_err(|e| format!("WebDAV 同步操作锁定失败: {}", e))?;
        let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
        let config = state.config.lock().map_err(|e| e.to_string())?.clone();
        let credentials = app_config::resolved_webdav_credentials(&config)?;
        let downloaded = webdav_sync::download(&credentials)?;
        let backup_dir = backup_mgr::get_backup_dir_for_file(&file_path, &config);
        backup_mgr::do_backup(&file_path, &backup_dir, "WebDAV 恢复前备份")?;
        let import_result = data_package::import_split_package(
            &file_path,
            &downloaded.document,
            &downloaded.attachments,
        )?;
        backup_mgr::cleanup_old_backups(&backup_dir, config.backup_count)?;
        let portable_config: Value = serde_json::from_slice(&downloaded.config)
            .map_err(|e| format!("解析 WebDAV 配置组件失败: {}", e))?;
        let is_v1 = portable_config.get("format").and_then(Value::as_str)
            == Some("mold-management-portable-config");
        if !is_v1
            || portable_config
                .get("version")
                .and_then(Value::as_u64)
                .map(|v| v != 1 && v != 2)
                .unwrap_or(false)
        {
            return Err("WebDAV 配置组件格式无效".to_string());
        }
        let mut next = config;
        if let Some(value) = portable_config.get("allowDelete").and_then(Value::as_bool) {
            next.allow_delete = value;
        }
        if let Some(values) = portable_config
            .get("dieMachineTypes")
            .and_then(Value::as_array)
        {
            next.die_machine_types = values
                .iter()
                .filter_map(Value::as_str)
                .map(ToString::to_string)
                .collect();
        }
        if let Some(values) = portable_config.get("punchSpecs").and_then(Value::as_array) {
            next.punch_specs = values
                .iter()
                .filter_map(Value::as_str)
                .map(ToString::to_string)
                .collect();
        }
        // v2：合并还原 AI 跨会话记忆（远端为空时保留本机记忆，避免新部署电脑覆盖远端空白）。
        if let Some(memory) = portable_config
            .get("agentMemory")
            .and_then(Value::as_array)
            .filter(|arr| !arr.is_empty())
        {
            let remote: Vec<String> = memory
                .iter()
                .filter_map(Value::as_str)
                .map(ToString::to_string)
                .collect();
            // 合并去重：保留远端全部 + 本机独有的（按内容去重），上限 30 条（与 append_agent_memory 一致）。
            let mut merged = remote.clone();
            for item in &next.agent_memory {
                if !merged.contains(item) {
                    merged.push(item.clone());
                }
            }
            if merged.len() > 30 {
                merged = merged.split_off(merged.len() - 30);
            }
            next.agent_memory = merged;
        }
        // v2：合并还原 AI 服务配置档案（不含 API Key；Key 存系统凭据库，需各电脑自行配置）。
        if let Some(agent_config) = portable_config.get("agentConfig") {
            if let Some(profiles) = agent_config.get("profiles").and_then(Value::as_array) {
                let remote_profiles: Vec<AgentProfile> = profiles
                    .iter()
                    .filter_map(|value| serde_json::from_value::<AgentProfile>(value.clone()).ok())
                    .collect();
                if !remote_profiles.is_empty() {
                    // 以远端档案为准，保留本机档案作为补充（按 id 去重），避免覆盖本机独有配置。
                    let mut merged_profiles: Vec<AgentProfile> = remote_profiles.clone();
                    for profile in &next.agent.profiles {
                        if !merged_profiles.iter().any(|p| p.id == profile.id) {
                            merged_profiles.push(profile.clone());
                        }
                    }
                    next.agent.profiles = merged_profiles;
                }
            }
            if let Some(active) = agent_config.get("active").and_then(Value::as_str) {
                if !active.is_empty()
                    && next.agent.profiles.iter().any(|p| p.id == active)
                {
                    next.agent.active = active.to_string();
                }
            }
        }
        // v2：合并还原 AI 知识库条目（远端为空时保留本机）。
        if let Some(knowledge) = portable_config
            .get("agentKnowledge")
            .and_then(Value::as_array)
            .filter(|arr| !arr.is_empty())
        {
            let remote: Vec<String> = knowledge
                .iter()
                .filter_map(Value::as_str)
                .map(ToString::to_string)
                .collect();
            let mut merged = remote.clone();
            for item in &next.agent_knowledge {
                if !merged.contains(item) {
                    merged.push(item.clone());
                }
            }
            next.agent_knowledge = merged;
        }
        next.webdav.last_etag = Some(
            downloaded
                .etag
                .clone()
                .unwrap_or_else(|| "__NO_ETAG__".to_string()),
        );
        next.webdav.last_downloaded_at = Some(Local::now().to_rfc3339());
        app_config::persist_config(&state, next)?;
        Ok(json!({
            "success": true,
            "etag": downloaded.etag,
            "sha256": downloaded.sha256,
            "checksumVerified": true,
            "importResult": import_result,
        }))
    })
    .await
    .map_err(|e| format!("执行 WebDAV 下载恢复失败: {}", e))?
}


#[tauri::command]
pub(crate) fn get_supabase_config(state: State<AppState>) -> Result<Value, String> {
    let config = state.config.lock().map_err(|e| e.to_string())?.clone();
    Ok(json!({
        "url": config.supabase.url,
        "configured": config.supabase.is_configured(),
    }))
}


#[tauri::command]
pub(crate) fn set_supabase_config(
    state: State<AppState>,
    url: String,
    service_key: String,
) -> Result<Value, String> {
    let mut config = state.config.lock().map_err(|e| e.to_string())?.clone();
    config.supabase = supabase::SupabaseConfig {
        url: url.trim().to_string(),
        service_key: service_key.trim().to_string(),
        ..Default::default()
    };
    let supabase_cfg = config.supabase.clone();
    let config_path = state.config_path.lock().map_err(|e| e.to_string())?.clone();
    app_config::save_config(&config_path, &config)?;
    // 更新运行中的客户端配置（全局单例 + AppState 实例）
    supabase::update_global_config(supabase_cfg.clone());
    state.supabase_client.update_config(supabase_cfg);
    Ok(json!({ "success": true }))
}


#[tauri::command]
pub(crate) async fn test_supabase_connection(state: State<'_, AppState>) -> Result<Value, String> {
    let client = state.supabase_client.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let count = client.test_connection()?;
        Ok::<Value, String>(json!({ "success": true, "screwCount": count }))
    })
    .await
    .map_err(|e| format!("执行 Supabase 连接测试失败: {}", e))?
}


/// 从云端拉取全部业务表并替换本地（云端为真源）。返回拉取到的行数统计。
pub(crate) fn pull_supabase_to_local(
    client: &supabase::SupabaseClient,
    file_path: &str,
    config: &Config,
) -> Result<Value, String> {
    // 双保险：合并前先备份当前本地库（云端数据被误操作/损坏时可恢复）。
    if Path::new(file_path).exists() {
        let backup_dir = backup_mgr::get_backup_dir_for_file(file_path, config);
        let _ = backup_mgr::do_backup(file_path, &backup_dir, "云端同步前备份");
    }
    // 增量合并（与启动自动同步同路径）：有水位按表拉增量 upsert，
    // 无水位（首次/异常）自动全量。此前手动拉取是整表替换——
    // 每次都全量重写所有业务表，用户体感"拉取不是增量"。
    sync_from_cloud(client, file_path)
}


/// 从云端拉取全部业务表并合并到本地 SQLite（云端为真源）。
#[tauri::command]
pub(crate) async fn pull_supabase_now(state: State<'_, AppState>) -> Result<Value, String> {
    // 离线模式：拒绝手动拉取，明确告知（前端入口也会隐藏）
    if app_config::offline_mode_enabled() {
        return Err("离线模式已开启：云端拉取已暂停，请先在设置中关闭离线模式".to_string());
    }
    let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    let config = state.config.lock().map_err(|e| e.to_string())?.clone();
    let client = state.supabase_client.clone();
    tauri::async_runtime::spawn_blocking(move || {
        // 附件元数据同步与业务表拉取同在阻塞线程执行：
        // reqwest::blocking 客户端在 async 上下文中析构会 panic
        // （Cannot drop a runtime where blocking is not allowed），
        // 曾导致手动拉取命令卡死转圈。
        sync_attachment_metas(&file_path, &client);
        pull_supabase_to_local(&client, &file_path, &config)
    })
    .await
    .map_err(|e| format!("执行 Supabase 拉取失败: {}", e))?
}


/// 全局同步锁：同一时刻只允许一个同步任务（启动自动同步 / 手动拉取）执行，
/// 避免多个线程并发持锁写 SQLite / 并发拉云端，导致本地写被数据库锁卡住。
pub(crate) static SYNC_LOCK: std::sync::OnceLock<std::sync::Mutex<()>> = std::sync::OnceLock::new();
pub(crate) fn sync_lock() -> &'static std::sync::Mutex<()> {
    SYNC_LOCK.get_or_init(|| std::sync::Mutex::new(()))
}

/// 增量同步：从云端拉取各表自上次水位以来变更的行，合并到本地。
/// - 无水位（首次）→ 全量拉取 + 逐表记录水位
/// - 有水位 → 每表按自己的 `updated_at > 水位` 拉取并 upsert
/// - 旧版全局 `last_sync_at` 仅作为升级后的首次迁移起点
///
/// 一致性模型（云端软删除）：
/// - 云端删除是**标记废弃**（deleted_at），不再物理删除 → 「云端已删」与「本地缺行」不再同形。
///   见 supabase/migrate_2026-09-15_soft_delete.sql。
/// - 拉到的墓碑行（deleted_at 非空）→ 删除本地对应行，这是唯一可信的删除信号。
/// - 本地有效行数 < 云端有效行数 → 判定本地落后（水位已推进但历史行从未拉取，
///   症状为「同步提示成功 100+ 条、列表只剩最近变动的几行」），强制全量补齐该表。
/// - 本地有、云端 id 集合里没有的行：**只报告不删除**（历史事故：曾据此误删大量真实数据）。
pub(crate) fn sync_from_cloud(client: &supabase::SupabaseClient, file_path: &str) -> Result<Value, String> {
    // 锁中毒（某次同步 panic）不应永久卡死后续所有同步：直接接管锁继续执行。
    let _guard = sync_lock().lock().unwrap_or_else(|p| p.into_inner());
    sync_from_cloud_inner(client, file_path)
}

/// 按云端墓碑标记（`deleted_at`）把拉取结果分流：
/// 返回 (有效行, 已废弃行)。`deleted_at` 为空或缺失 = 有效；非空 = 云端已标记废弃，
/// 本地应删除对应行（这是唯一可信的删除信号）。
fn split_tombstones(
    rows: Vec<std::collections::HashMap<String, String>>,
) -> (
    Vec<std::collections::HashMap<String, String>>,
    Vec<std::collections::HashMap<String, String>>,
) {
    rows.into_iter()
        .partition(|row| row.get("deleted_at").map_or(true, |v| v.trim().is_empty()))
}

/// 从行里取出某列（如主键、updated_at）的非空值。
fn column_values(
    rows: &[std::collections::HashMap<String, String>],
    column: &str,
) -> Vec<String> {
    rows.iter()
        .filter_map(|row| row.get(column))
        .filter(|value| !value.trim().is_empty())
        .cloned()
        .collect()
}

fn sync_from_cloud_inner(client: &supabase::SupabaseClient, file_path: &str) -> Result<Value, String> {
    let conn = db::connect(file_path)?;
    let legacy_watermark = db::meta_get(&conn, "last_sync_at")?;
    drop(conn);
    let all = excel::SHEETS
        .iter()
        .map(|(name, _)| *name)
        .collect::<Vec<_>>();
    let mut total = 0u64;
    let mut buried_total = 0u64;
    let mut obj = serde_json::Map::new();
    let mut incremental = legacy_watermark.is_some();
    // 本次会话强制全量补齐过的表（本地行数曾少于云端）与仍未补齐的差异（供界面如实提示）
    let mut repaired: Vec<String> = Vec::new();
    let mut drift: Vec<Value> = Vec::new();

    for sheet_name in &all {
        let watermark_key = format!("last_sync_at:{}", sheet_name);
        let conn = db::connect(file_path)?;
        let table_watermark =
            db::meta_get(&conn, &watermark_key)?.or_else(|| legacy_watermark.clone());
        drop(conn);
        incremental |= table_watermark.is_some();

        // 无 id 列的库存汇总表：恒全量拉取（增量/水位路径对它们无效，会 42703），
        // 跳过水位推进；本地由业务主键唯一索引保证 REPLACE 去重。
        let idless = supabase::is_idless_sheet(sheet_name);
        let key_col = if idless {
            supabase::table_name_en(sheet_name)
                .and_then(supabase::idless_pk_col)
                .unwrap_or("id")
        } else {
            "id"
        };

        let mut rows = client.pull_table(
            sheet_name,
            if idless { None } else { table_watermark.as_deref() },
        )?;
        // LWW 保护：拉取窗口内用户新编辑的行（outbox 有 pending 条目）不能被云端旧值
        // 盲覆盖（INSERT OR REPLACE 无新旧比较）——跳过这些行，等补推时以本地为准上云。
        {
            let conn = db::connect(file_path)?;
            let pending_ids = outbox::pending_ids_for_sheet(&conn, sheet_name);
            drop(conn);
            rows.retain(|r| r.get("id").map_or(true, |id| !pending_ids.contains(id.as_str())));
        }
        // 本次拉到的全部 updated_at（含墓碑行）：水位必须覆盖墓碑，否则下次又重复拉。
        let mut observed_at = column_values(&rows, "updated_at");
        let (live, buried) = split_tombstones(rows);

        total += live.len() as u64;
        obj.insert(sheet_name.to_string(), json!(live.len()));

        let mut conn = db::connect(file_path)?;
        if !live.is_empty() {
            db::upsert_rows(&mut conn, sheet_name, &live)?;
        }
        // 应用云端废弃标记：删除本地对应行。
        // 注意与旧「id 对账」的本质区别——删除依据是云端明确给出的 deleted_at，
        // 而不是「云端 id 集合里没有这个 id」的推断（后者会误删，见 db::report_absent_ids 注释）。
        if !buried.is_empty() {
            let keys = column_values(&buried, key_col);
            match db::delete_rows_by_key(&mut conn, sheet_name, key_col, &keys) {
                Ok(0) => {}
                Ok(n) => {
                    buried_total += n as u64;
                    eprintln!("「{}」应用云端废弃标记：清理本地 {} 条", sheet_name, n);
                }
                Err(e) => eprintln!("「{}」应用云端废弃标记失败（下轮重试）: {}", sheet_name, e),
            }
        }

        // 一致性守卫：本地有效行数 < 云端有效行数 = 本地落后（水位已推进但历史行从未拉取，
        // 症状为「同步提示成功 100+ 条、列表只剩最近变动的几行」）。此时不受水位限制，
        // 整表强制全量补齐一次。
        if !idless {
            if let Ok(Some(cloud_live)) = client.count_table(sheet_name) {
                let local_live = db::count_rows(&conn, sheet_name).unwrap_or(0);
                if local_live < cloud_live {
                    eprintln!(
                        "「{}」本地 {} 行 < 云端 {} 行，判定本地落后，强制全量补齐",
                        sheet_name, local_live, cloud_live
                    );
                    match client.pull_table(sheet_name, None) {
                        Ok(full_rows) => {
                            observed_at.extend(column_values(&full_rows, "updated_at"));
                            let (full_live, full_buried) = split_tombstones(full_rows);
                            if !full_live.is_empty() {
                                db::upsert_rows(&mut conn, sheet_name, &full_live)?;
                            }
                            if !full_buried.is_empty() {
                                let keys = column_values(&full_buried, key_col);
                                let _ = db::delete_rows_by_key(&mut conn, sheet_name, key_col, &keys);
                            }
                            let after = db::count_rows(&conn, sheet_name).unwrap_or(0);
                            repaired.push(sheet_name.to_string());
                            // 只把「补齐新增的行」计入统计，避免与前面增量已计的行重复累加。
                            let gained = after.saturating_sub(local_live);
                            total += gained;
                            obj.insert(sheet_name.to_string(), json!(live.len() as u64 + gained));
                            if after < cloud_live {
                                // 补齐后仍不足：如实报告，不再隐藏（提示用户人工核对云端）。
                                eprintln!(
                                    "「{}」全量补齐后本地 {} 行仍少于云端 {} 行，请人工核对",
                                    sheet_name, after, cloud_live
                                );
                                drift.push(json!({
                                    "sheet": sheet_name,
                                    "kind": "missing",
                                    "local": after,
                                    "cloud": cloud_live,
                                }));
                            }
                        }
                        Err(e) => {
                            eprintln!("「{}」强制全量补齐失败（下轮重试）: {}", sheet_name, e);
                        }
                    }
                } else if local_live > cloud_live {
                    // 本地多出：云端软删后已删行的 id 仍在云端集合内，
                    // 「本地多出」只可能来自本地新增/待推送或云端历史物理删除残留，**绝不能自动删**。
                    eprintln!(
                        "「{}」本地 {} 行 > 云端有效 {} 行（已保留本地数据，等待人工核对）",
                        sheet_name, local_live, cloud_live
                    );
                }
            }
        }

        // 差异报告（只报告不删除）：本地有、云端 id 集合里没有的行。
        // 历史根因：这里曾是「删除对账」，一旦云端 id 列表不完整（分页中断 / RLS 静默过滤 /
        // 表名映射异常）就会把大量真实数据当孤儿误删且不可逆。
        if !idless {
            if let Ok(Some(cloud_ids)) = client.pull_table_ids(sheet_name) {
                let protected = outbox::pending_ids_for_sheet(&conn, sheet_name);
                let cloud_set: std::collections::HashSet<String> = cloud_ids.into_iter().collect();
                match db::report_absent_ids(&conn, sheet_name, &cloud_set, &protected) {
                    Ok((0, _)) => {}
                    Ok((n, sample)) => {
                        eprintln!(
                            "「{}」本地有 {} 行云端不存在（已保留，不删除）：{}",
                            sheet_name,
                            n,
                            sample.join(", ")
                        );
                        drift.push(json!({
                            "sheet": sheet_name,
                            "kind": "localOnly",
                            "count": n,
                            "sample": sample,
                        }));
                    }
                    Err(e) => eprintln!("「{}」差异核对失败（跳过，不阻断同步）: {}", sheet_name, e),
                }
            }
        }

        // 本表成功写入本地后再推进自己的水位，避免其他表的较新时间戳
        // 越过本表尚未拉取的更新。无 id 表不设水位（恒全量）。
        if !idless {
            let mut next_watermark = table_watermark.clone();
            for ts in &observed_at {
                if next_watermark
                    .as_deref()
                    .map_or(true, |cur| ts.as_str() > cur)
                {
                    next_watermark = Some(ts.clone());
                }
            }
            let next_watermark =
                next_watermark.unwrap_or_else(|| "1970-01-01T00:00:00.000Z".to_string());
            db::meta_set(&conn, &watermark_key, &next_watermark)?;
        }
    }

    // 全部表均已建立独立水位，移除旧版全局值，完成一次性迁移。
    let conn = db::connect(file_path)?;
    db::meta_remove(&conn, "last_sync_at")?;

    let mut result = json!({
        "success": true,
        "total": total,
        "incremental": incremental,
        "buried": buried_total,
    });
    result["tables"] = Value::Object(obj);
    if !repaired.is_empty() {
        result["repaired"] = json!(repaired);
    }
    if !drift.is_empty() {
        result["drift"] = json!(drift);
    }
    Ok(result)
}


/// 启动时自动从云端拉取最新数据（桌面端为主端，上云即实时同步）。
/// 安全策略：先重放本地待推送队列（outbox），仅当本地改动已全部上云
/// （pending == 0）才拉取合并；否则本地有未同步的改动，跳过拉取防覆盖丢失。
///
/// 同步期间通过 `sync-status` 事件向前端广播状态，使界面显示「正在从云端同步」提示，
/// 避免用户误以为需要手动点击同步（与移动端登录后自动加载提示一致）。
/// 事件载荷：{"status":"syncing"|"done"|"skipped"|"error", "message": "…"}
pub(crate) fn auto_pull_supabase(app: &tauri::AppHandle, file_path: &str) {
    // 离线模式：完全离线使用，不发起任何云端请求（outbox 照常入队但不发送）
    if app_config::offline_mode_enabled() {
        let _ = app.emit(
            "sync-status",
            json!({ "status": "skipped", "message": "离线模式：云端同步已暂停" }),
        );
        return;
    }
    let Some(client) = supabase::global() else {
        return;
    };
    if !client.is_configured() {
        return;
    }
    // 未登录（员工账号未登录）时跳过云端拉取：本地数据照常使用。
    if !client.is_logged_in() {
        eprintln!("未登录，跳过启动自动同步");
        let _ = app.emit(
            "sync-status",
            json!({ "status": "skipped", "message": "未登录，已跳过云端同步" }),
        );
        return;
    }
    // 通知前端：启动自动同步开始。
    let _ = app.emit(
        "sync-status",
        json!({ "status": "syncing", "message": "正在从云端同步数据…" }),
    );
    // 先补推本地未上云的改动。
    let skip = match outbox::retry_all(file_path) {
        Ok((_, remain)) if remain > 0 => {
            eprintln!("启动自动同步跳过：仍有 {} 条本地改动未推送云端，防止拉取覆盖丢失。", remain);
            Some(format!("本地有 {} 条改动未推送，已跳过拉取以防覆盖", remain))
        }
        Ok(_) => None,
        Err(error) => {
            eprintln!("启动自动同步失败（outbox 重放错误）: {}", error);
            Some(format!("本地改动重放失败：{}", error))
        }
    };
    if let Some(msg) = skip {
        let _ = app.emit(
            "sync-status",
            json!({ "status": "skipped", "message": msg }),
        );
        return;
    }
    // 附件元数据合并（PWA 等其他端上传的附件）
    sync_attachment_metas(file_path, &client);
    // 本地改动已全部上云，从云端增量拉取最新数据合并到本地。
    let done = match sync_from_cloud(&client, file_path) {
        Ok(result) => {
            let total = result["total"].as_u64().unwrap_or(0);
            let buried = result["buried"].as_u64().unwrap_or(0);
            let repaired = result["repaired"]
                .as_array()
                .map(|a| a.len())
                .unwrap_or(0);
            eprintln!(
                "启动自动同步完成：共 {} 行，增量模式 {}，补齐 {} 张表，废弃清理 {} 条",
                total, result["incremental"], repaired, buried
            );
            let mut msg = format!("已从云端同步 {} 行数据", total);
            if repaired > 0 {
                msg.push_str(&format!("，其中 {} 张表本地缺行已全量补齐", repaired));
            }
            if buried > 0 {
                msg.push_str(&format!("，清理 {} 条云端已废弃记录", buried));
            }
            msg
        }
        Err(error) => {
            eprintln!("启动自动同步拉取失败（云端不可用），保留本地数据: {}", error);
            let msg = if !client.is_logged_in() {
                // 拉取过程触发会话刷新失败/401：登录态已失效，明确提示重新登录，
                // 避免用户以为「已登录却同步不了」。
                "云端登录已失效，请在「个人中心」重新登录后重试".to_string()
            } else {
                format!("云端拉取失败，保留本地数据：{}", error)
            };
            // 失败必须以 error 状态广播：此前发 done 会让前端隐藏同步提示，用户无感知。
            let _ = app.emit(
                "sync-status",
                json!({ "status": "error", "message": msg }),
            );
            return;
        }
    };
    // 通知前端：同步结束（前端据此隐藏提示）。
    let _ = app.emit(
        "sync-status",
        json!({ "status": "done", "message": done }),
    );
}


/// 重放本地待推送队列（outbox）：上次云端推送失败的变更在此补推。
#[tauri::command]
pub(crate) async fn retry_sync_outbox(state: State<'_, AppState>) -> Result<Value, String> {
    // 离线模式：不发起云端请求，队列原样保留（本地改动零丢失，退出离线模式后统一补推）
    if app_config::offline_mode_enabled() {
        return Ok(json!({ "success": true, "sent": 0, "remain": -1, "offline": true }));
    }
    let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    // 阻塞线程执行：重放含逐条云端网络推送，移出主线程避免界面长时间无响应。
    tauri::async_runtime::spawn_blocking(move || {
        let (sent, remain) = outbox::retry_all(&file_path)?;
        Ok(json!({ "success": true, "sent": sent, "remain": remain }))
    })
    .await
    .map_err(|e| format!("重放待推送队列失败: {}", e))?
}


/// 查询待推送队列状态（供界面提示「有 N 条变更待同步」）。
/// dead = 已放弃重试的失败记录（本地变更未到达云端，需用户人工处理）。
#[tauri::command]
pub(crate) async fn get_sync_outbox_status(state: State<'_, AppState>) -> Result<Value, String> {
    let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let conn = db::connect(&file_path)?;
        let pending = outbox::pending_count(&conn);
        let dead = outbox::dead_count(&conn);
        Ok(json!({ "success": true, "pending": pending, "dead": dead }))
    })
    .await
    .map_err(|e| format!("查询同步队列失败: {}", e))?
}


/// 员工账号登录：username 映射为 username@mold.local，走 Supabase Auth password grant。
/// 成功后登录态立即生效（云端同步恢复），前端随后可触发一次云端拉取补齐数据。
#[tauri::command]
pub(crate) async fn login_supabase(
    state: State<'_, AppState>,
    username: String,
    password: String,
) -> Result<Value, String> {
    let client = state.supabase_client.clone();
    tauri::async_runtime::spawn_blocking(move || client.login(&username, &password))
        .await
        .map_err(|e| format!("执行登录失败: {}", e))?
}


/// 查询当前登录会话状态（logged_in / email），供前端判断是否已登录。
#[tauri::command]
pub(crate) fn get_supabase_session(state: State<AppState>) -> Value {
    state.supabase_client.session()
}


/// 退出登录：清空内存与持久化会话，之后云端同步暂停（本地数据照常可用）。
#[tauri::command]
pub(crate) async fn logout_supabase(state: State<'_, AppState>) -> Result<Value, String> {
    let client = state.supabase_client.clone();
    // 阻塞线程执行：logout 会等 auth 锁（可能被同步线程持锁网络请求），
    // 移出主线程避免「退出登录无响应」。
    tauri::async_runtime::spawn_blocking(move || {
        client.logout();
        Ok(json!({ "success": true }))
    })
    .await
    .map_err(|e| format!("执行退出登录失败: {}", e))?
}
