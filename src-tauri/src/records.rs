//! 业务数据 CRUD、操作日志、附件与系统设置命令。
use serde_json::{json, Value};
use tauri::{Emitter, State};
use std::collections::HashMap;

use crate::app_config::{self, AppState};
use crate::{attachments, db, excel, log};

#[tauri::command]
pub(crate) async fn get_all_records(
    state: State<'_, AppState>,
    sheet_name: String,
) -> Result<Vec<Value>, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    // 阻塞线程执行：大表 JSON 序列化不阻塞主线程，避免列表加载时界面卡顿。
    tauri::async_runtime::spawn_blocking(move || {
        let items = excel::get_all(&path, &sheet_name)?;
        Ok(items
            .into_iter()
            .map(|m| serde_json::to_value(m).unwrap_or(json!({})))
            .collect::<Vec<_>>())
    })
    .await
    .map_err(|e| format!("读取数据失败: {}", e))?
}


#[tauri::command]
pub(crate) async fn get_record(
    state: State<'_, AppState>,
    sheet_name: String,
    id: String,
) -> Result<Option<Value>, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let item = excel::get_by_id(&path, &sheet_name, &id)?;
        Ok(item.map(|m| serde_json::to_value(m).unwrap_or(json!({}))))
    })
    .await
    .map_err(|e| format!("读取记录失败: {}", e))?
}


#[tauri::command]
pub(crate) async fn add_record(
    state: State<'_, AppState>,
    sheet_name: String,
    item: Value,
) -> Result<Value, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    // 将所有值转为字符串，数组用逗号连接
    let map: std::collections::HashMap<String, String> = item
        .as_object()
        .map(|obj| {
            obj.iter()
                .map(|(k, v)| {
                    let val = match v {
                        Value::String(s) => s.clone(),
                        Value::Number(n) => n.to_string(),
                        Value::Bool(b) => b.to_string(),
                        Value::Null => String::new(),
                        Value::Array(arr) => arr
                            .iter()
                            .filter_map(|item| match item {
                                Value::String(s) => Some(s.clone()),
                                Value::Number(n) => Some(n.to_string()),
                                Value::Bool(b) => Some(b.to_string()),
                                _ => None,
                            })
                            .collect::<Vec<_>>()
                            .join(","),
                        _ => v.to_string(),
                    };
                    (k.clone(), val)
                })
                .collect()
        })
        .ok_or("无效的数据格式")?;
    // 阻塞线程执行：新增含云端取号（next_id），移出主线程避免界面卡死/无响应。
    tauri::async_runtime::spawn_blocking(move || {
        let result = excel::add_row(&path, &sheet_name, &map)?;
        Ok(serde_json::to_value(result).unwrap_or(json!({})))
    })
    .await
    .map_err(|e| format!("执行新增失败: {}", e))?
}


#[tauri::command]
pub(crate) async fn update_record(
    state: State<'_, AppState>,
    sheet_name: String,
    id: String,
    data: Value,
) -> Result<Value, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    // 将所有值转为字符串，数组用逗号连接
    let map: std::collections::HashMap<String, String> = data
        .as_object()
        .map(|obj| {
            obj.iter()
                .map(|(k, v)| {
                    let val = match v {
                        Value::String(s) => s.clone(),
                        Value::Number(n) => n.to_string(),
                        Value::Bool(b) => b.to_string(),
                        Value::Null => String::new(),
                        Value::Array(arr) => arr
                            .iter()
                            .filter_map(|item| match item {
                                Value::String(s) => Some(s.clone()),
                                Value::Number(n) => Some(n.to_string()),
                                Value::Bool(b) => Some(b.to_string()),
                                _ => None,
                            })
                            .collect::<Vec<_>>()
                            .join(","),
                        _ => v.to_string(),
                    };
                    (k.clone(), val)
                })
                .collect()
        })
        .ok_or("无效的数据格式")?;
    // 阻塞线程执行：更新后后台推送云端，本地写移出主线程。
    tauri::async_runtime::spawn_blocking(move || {
        let result = excel::update_row(&path, &sheet_name, &id, &map)?;
        Ok(serde_json::to_value(result).unwrap_or(json!({})))
    })
    .await
    .map_err(|e| format!("执行更新失败: {}", e))?
}


#[tauri::command]
pub(crate) async fn delete_record(
    state: State<'_, AppState>,
    sheet_name: String,
    id: String,
) -> Result<bool, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    tauri::async_runtime::spawn_blocking(move || {
        // 附件云端先行（附件索引为文件存储，无法与 SQLite 同事务）：
        // 云端附件删除失败时在此中止，本地主记录保留，用户重试即可续删；
        // 反过来先删主行会因重试时 deleted=false 永久跳过附件清理。
        if sheet_name == "螺丝规格表" {
            attachments::delete_for_screw(&path, &id)?;
        }
        // 主行 + 关联表 + 库存汇总在同一事务内原子删除并级联清理。
        excel::delete_row_cascade(&path, &sheet_name, &id)
    })
    .await
    .map_err(|e| format!("执行删除失败: {}", e))?
}


#[tauri::command]
pub(crate) async fn get_operation_logs(
    state: State<'_, AppState>,
    limit: i64,
    offset: i64,
) -> Result<Value, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    let client = state.supabase_client.clone();
    // 阻塞线程执行：合并本地 + 云端日志（云端查询含网络请求），
    // 移出主线程避免点开日志页时界面卡死/无响应。
    tauri::async_runtime::spawn_blocking(move || {
        let conn = db::connect(&path)?;
        log::ensure_table(&conn)?;

        let limit = limit.max(1).min(1000);
        let offset = offset.max(0);

        // PC 端统一视图 = 合并本地 + 云端日志：
        // - 本地 SQLite：本机全部操作（含历史离线日志）
        // - 云端 Supabase：所有端（PWA/移动/其他 PC）的操作
        // 注意：PostgREST 对无行级权限的角色返回 HTTP 200 + 空数组（而非报错），
        // 若把「成功但为空」直接当云端数据返回，本地日志会被误判覆盖，导致日志页
        // 一直空白。因此合并逻辑天然免疫此问题：云端为空时本地日志照常展示。
        // 以 (ts, tableName, operation, recordId) 去重，云端后写覆盖本地（优先云端）；
        // rowKey 加来源前缀，避免本地/云端自增 id 撞号导致前端 row-key 冲突。
        let mut merged: HashMap<(i64, String, String, String), Value> = HashMap::new();
        for item in log::get_logs(&conn, 10_000, 0)? {
            if let Some(key) = log_key(&item) {
                merged.entry(key).or_insert_with(|| with_row_key(item, "L"));
            }
        }
        if client.is_configured() {
            if let Ok(items) = client.select_operation_logs(1000, 0) {
                if let Some(arr) = items.as_array() {
                    for item in arr {
                        if let Some(key) = log_key(item) {
                            // 云端优先：同键覆盖本地副本（云端含其他端数据，记录更权威）
                            merged.insert(key, with_row_key(item.clone(), "C"));
                        }
                    }
                }
            }
        }

        let mut all: Vec<Value> = merged.into_values().collect();
        all.sort_by(|a, b| {
            let ta = a.get("ts").and_then(|v| v.as_i64()).unwrap_or(0);
            let tb = b.get("ts").and_then(|v| v.as_i64()).unwrap_or(0);
            tb.cmp(&ta)
        });
        let total = all.len() as i64;
        let items: Vec<Value> = all
            .into_iter()
            .skip(offset as usize)
            .take(limit as usize)
            .collect();
        Ok(json!({ "total": total, "items": items, "source": "merged" }))
    })
    .await
    .map_err(|e| format!("读取操作日志失败: {}", e))?
}

/// 取日志去重键：`(ts, tableName, operation, recordId)`。
fn log_key(item: &Value) -> Option<(i64, String, String, String)> {
    let ts = item.get("ts")?.as_i64()?;
    let table = item.get("tableName")?.as_str()?.to_string();
    let operation = item.get("operation")?.as_str()?.to_string();
    let record_id = item
        .get("recordId")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    Some((ts, table, operation, record_id))
}

/// 注入带来源前缀的唯一行键（本地 L、云端 C），供前端 row-key 使用。
fn with_row_key(mut item: Value, prefix: &str) -> Value {
    if let Some(obj) = item.as_object_mut() {
        let id = obj
            .get("id")
            .and_then(|v| v.as_i64())
            .unwrap_or(0);
        obj.insert("rowKey".to_string(), json!(format!("{}{}", prefix, id)));
    }
    item
}


#[tauri::command]
pub(crate) async fn clear_operation_logs(state: State<'_, AppState>) -> Result<bool, String> {
    // 阻塞操作（本地 SQLite 写 + 云端 DELETE 网络请求）移出主线程，避免界面卡顿
    let path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    let client = state.supabase_client.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let conn = db::connect(&path)?;
        log::clear_logs(&conn)?;
        // 同步清空云端日志（尽力而为）。
        if let Err(error) = client.clear_operation_logs() {
            eprintln!("清空云端操作日志失败: {}", error);
        }
        Ok(true)
    })
    .await
    .map_err(|e| format!("清空操作日志失败: {}", e))?
}


#[tauri::command]
pub(crate) fn log_operation(
    state: State<AppState>,
    table_name: String,
    operation: String,
    record_id: String,
    summary: String,
) -> Result<(), String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let conn = db::connect(&path)?;
    log::log_operation(&conn, &table_name, &operation, &record_id, &summary)?;
    Ok(())
}


#[tauri::command]
pub(crate) fn list_screw_attachments(state: State<AppState>, screw_spec_id: String) -> Result<Value, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let items = attachments::list(&path, &screw_spec_id)?;
    serde_json::to_value(items).map_err(|e| e.to_string())
}


#[tauri::command]
pub(crate) fn get_screw_attachment_counts(state: State<AppState>) -> Result<Value, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let counts = attachments::counts(&path)?;
    serde_json::to_value(counts).map_err(|e| e.to_string())
}


#[tauri::command]
pub(crate) fn import_screw_attachment(
    state: State<AppState>,
    screw_spec_id: String,
    source_path: String,
) -> Result<Value, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let item = attachments::import(&path, &screw_spec_id, &source_path)?;
    serde_json::to_value(item).map_err(|e| e.to_string())
}


/// 读取包装箱标签产品模板（云端 box_label_preset，含 QAD 编码/打印类型）。
/// 云端不可达时由前端回退内置模板，不阻塞页面。
#[tauri::command]
pub(crate) async fn list_box_label_presets() -> Result<Value, String> {
    tauri::async_runtime::spawn_blocking(|| {
        let Some(client) = crate::supabase::global() else {
            return Err("云端未配置".to_string());
        };
        let rows = client.fetch_box_label_presets()?;
        serde_json::to_value(rows).map_err(|e| e.to_string())
    })
    .await
    .map_err(|e| format!("读取包装箱模板失败: {}", e))?
}

/// 保存包装箱标签产品模板（按品号 upsert 到云端 box_label_preset）。
#[tauri::command]
pub(crate) async fn save_box_label_preset(preset: Value) -> Result<Value, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let Some(client) = crate::supabase::global() else {
            return Err("云端未配置".to_string());
        };
        client.save_box_label_preset(&preset)?;
        Ok(serde_json::Value::Bool(true))
    })
    .await
    .map_err(|e| format!("保存包装箱模板失败: {}", e))?
}

/// 删除包装箱标签产品模板（云端 box_label_preset，按 id）。
#[tauri::command]
pub(crate) async fn delete_box_label_preset(id: String) -> Result<Value, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let Some(client) = crate::supabase::global() else {
            return Err("云端未配置".to_string());
        };
        client.delete_box_label_preset(&id)?;
        Ok(serde_json::Value::Bool(true))
    })
    .await
    .map_err(|e| format!("删除包装箱模板失败: {}", e))?
}

#[tauri::command]
pub(crate) async fn read_screw_attachment(
    state: State<'_, AppState>,
    attachment_id: String,
) -> Result<Value, String> {
    // read_content 含云端懒下载（阻塞 reqwest），必须 spawn_blocking，理由同 get_screw_attachment_path
    let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    tauri::async_runtime::spawn_blocking(move || attachments::read_content(&file_path, &attachment_id))
        .await
        .map_err(|e| format!("读取附件失败: {}", e))?
}

/// 返回附件元数据（含本地路径信息，供调试；正文二进制走 read_screw_attachment_raw）。
/// 注意：content_path 内部含云端懒下载（阻塞 reqwest，本地缺失时首次打开会下载整个附件），
/// 必须放 spawn_blocking——同步命令跑在主线程上，直接阻塞会导致 WebView 白屏无响应
/// （Windows 典型"程序未响应/是否结束进程"）。
#[tauri::command]
pub(crate) async fn get_screw_attachment_path(
    state: State<'_, AppState>,
    attachment_id: String,
) -> Result<Value, String> {
    let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    tauri::async_runtime::spawn_blocking(move || attachments::content_path(&file_path, &attachment_id))
        .await
        .map_err(|e| format!("读取附件信息失败: {}", e))?
}

/// 读取附件原始字节（tauri::ipc::Response 裸二进制传输，不经 JSON/base64 序列化）。
/// 云端懒下载（阻塞 reqwest）必须在 spawn_blocking 中执行：同步命令跑在 async 运行时上，
/// 直接阻塞会占用运行时线程导致其它命令排队（表现为程序短暂无响应）。
#[tauri::command]
pub(crate) async fn read_screw_attachment_raw(
    state: State<'_, AppState>,
    attachment_id: String,
) -> Result<tauri::ipc::Response, String> {
    let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let (_attachment, bytes) = attachments::read_bytes(&file_path, &attachment_id)?;
        Ok(tauri::ipc::Response::new(bytes))
    })
    .await
    .map_err(|e| format!("读取附件失败: {}", e))?
}


#[tauri::command]
pub(crate) fn update_screw_attachment(
    state: State<AppState>,
    attachment_id: String,
    display_name: Option<String>,
    annotations: Option<Vec<Value>>,
    sort_order: Option<usize>,
) -> Result<Value, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let item = attachments::update(&path, &attachment_id, display_name, annotations, sort_order)?;
    serde_json::to_value(item).map_err(|e| e.to_string())
}


#[tauri::command]
pub(crate) fn delete_screw_attachment(state: State<AppState>, attachment_id: String) -> Result<bool, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    attachments::delete(&path, &attachment_id)
}


#[tauri::command]
pub(crate) async fn calculate_stock(
    state: State<'_, AppState>,
    stock_type: String,
) -> Result<Value, String> {
    // 全量库存 = 6 次全表扫描 + 重建汇总表，数据量增长后属重计算，移出主线程
    let path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    tauri::async_runtime::spawn_blocking(move || {
        if stock_type == "all" {
            let types = ["punch", "die", "belt", "mainMold", "scissor", "upperPunch"];
            let mut results = serde_json::Map::new();
            for t in types {
                let data = excel::calculate_stock(&path, t)?;
                results.insert(
                    t.to_string(),
                    serde_json::to_value(data).unwrap_or(json!([])),
                );
            }
            Ok(Value::Object(results))
        } else {
            let data = excel::calculate_stock(&path, &stock_type)?;
            Ok(serde_json::to_value(data).unwrap_or(json!([])))
        }
    })
    .await
    .map_err(|e| format!("计算库存失败: {}", e))?
}


#[tauri::command]
pub(crate) fn get_allow_delete(state: State<AppState>) -> Result<bool, String> {
    let config = state.config.lock().map_err(|e| e.to_string())?;
    Ok(config.allow_delete)
}


/// 读取离线模式（完全离线使用：暂停云端同步/推送/拉取与更新检查）。
#[tauri::command]
pub(crate) fn get_offline_mode(state: State<AppState>) -> Result<bool, String> {
    let config = state.config.lock().map_err(|e| e.to_string())?;
    Ok(config.offline_mode)
}


/// 设置离线模式。开启后：本地读写照常，云端写入仅入 outbox 队列不发送，
/// 自动同步/拉取/更新检查全部暂停；关闭后统一补推并恢复同步。
#[tauri::command]
pub(crate) fn set_offline_mode(
    state: State<AppState>,
    app: tauri::AppHandle,
    offline: bool,
) -> Result<Value, String> {
    let mut config = state.config.lock().map_err(|e| e.to_string())?;
    let previous = config.offline_mode;
    config.offline_mode = offline;
    let config_path = state.config_path.lock().map_err(|e| e.to_string())?;
    if let Err(error) = app_config::save_config(&config_path, &config) {
        config.offline_mode = previous;
        return Err(error);
    }
    drop(config_path);
    drop(config);
    app_config::set_offline_mode_enabled(offline);
    let _ = app.emit(
        "sync-status",
        json!({
            "status": "skipped",
            "message": if offline {
                "已进入离线模式：本地照常使用，云端同步已暂停".to_string()
            } else {
                "已退出离线模式：本地变更将自动补推到云端".to_string()
            },
        }),
    );
    Ok(json!({ "success": true, "offline": offline }))
}


#[tauri::command]
pub(crate) fn set_allow_delete(state: State<AppState>, allow: bool) -> Result<Value, String> {
    let mut config = state.config.lock().map_err(|e| e.to_string())?;
    let previous = config.allow_delete;
    config.allow_delete = allow;
    let config_path = state.config_path.lock().map_err(|e| e.to_string())?;
    if let Err(error) = app_config::save_config(&config_path, &config) {
        config.allow_delete = previous;
        return Err(error);
    }
    Ok(json!({ "success": true }))
}


#[tauri::command]
pub(crate) fn get_die_machine_types(state: State<AppState>) -> Result<Vec<String>, String> {
    let config = state.config.lock().map_err(|e| e.to_string())?;
    Ok(config.die_machine_types.clone())
}


#[tauri::command]
pub(crate) fn set_die_machine_types(
    state: State<AppState>,
    machine_types: Vec<String>,
) -> Result<Value, String> {
    let mut normalized = Vec::new();
    for machine_type in machine_types {
        let value = machine_type.trim();
        if value.is_empty() {
            continue;
        }
        if value.chars().count() > 40 {
            return Err(format!("机型「{}」长度不能超过 40 个字符", value));
        }
        if !normalized
            .iter()
            .any(|item: &String| item.eq_ignore_ascii_case(value))
        {
            normalized.push(value.to_string());
        }
    }
    if normalized.is_empty() {
        return Err("牙板机型列表至少保留一个选项".to_string());
    }
    if normalized.len() > 100 {
        return Err("牙板机型列表最多允许 100 个选项".to_string());
    }

    let mut config = state.config.lock().map_err(|e| e.to_string())?;
    let previous = config.die_machine_types.clone();
    config.die_machine_types = normalized.clone();
    let config_path = state.config_path.lock().map_err(|e| e.to_string())?;
    if let Err(error) = app_config::save_config(&config_path, &config) {
        config.die_machine_types = previous;
        return Err(error);
    }
    Ok(json!({ "success": true, "machineTypes": normalized }))
}


#[tauri::command]
pub(crate) fn get_punch_specs(state: State<AppState>) -> Result<Vec<String>, String> {
    let config = state.config.lock().map_err(|e| e.to_string())?;
    Ok(config.punch_specs.clone())
}


#[tauri::command]
pub(crate) fn set_punch_specs(state: State<AppState>, specs: Vec<String>) -> Result<Value, String> {
    let mut normalized = Vec::new();
    for spec in specs {
        let value = spec.trim();
        if value.is_empty() {
            continue;
        }
        if value.chars().count() > 40 {
            return Err(format!("规格「{}」长度不能超过 40 个字符", value));
        }
        if !normalized
            .iter()
            .any(|item: &String| item.eq_ignore_ascii_case(value))
        {
            normalized.push(value.to_string());
        }
    }
    if normalized.is_empty() {
        return Err("冲头规格列表至少保留一个选项".to_string());
    }
    if normalized.len() > 100 {
        return Err("冲头规格列表最多允许 100 个选项".to_string());
    }

    let mut config = state.config.lock().map_err(|e| e.to_string())?;
    let previous = config.punch_specs.clone();
    config.punch_specs = normalized.clone();
    let config_path = state.config_path.lock().map_err(|e| e.to_string())?;
    if let Err(error) = app_config::save_config(&config_path, &config) {
        config.punch_specs = previous;
        return Err(error);
    }
    Ok(json!({ "success": true, "specs": normalized }))
}
