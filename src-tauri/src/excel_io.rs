//! 数据导出/导入（Excel、数据包、箱标签）与数据文件路径命令。
use serde_json::{json, Value};
use std::fs;
use std::path::Path;
use tauri::State;

use crate::app_config::{self, AppState};
use crate::{backup_mgr, data_package, excel, storage};

#[tauri::command]
pub(crate) fn export_data(state: State<AppState>) -> Result<Value, String> {
    // 兼容旧入口：导出全部业务表到单个 Excel（新流程请使用 export_excel_group）
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let bytes = excel::export_data(&path)?;
    use base64::Engine;
    let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
    Ok(json!({ "filename": "mold-data.xlsx", "data": b64 }))
}


#[tauri::command]
pub(crate) fn export_excel_group(
    state: State<AppState>,
    group_id: String,
    destination_path: String,
) -> Result<Value, String> {
    let destination = Path::new(&destination_path);
    if !destination
        .extension()
        .and_then(|value| value.to_str())
        .is_some_and(|value| value.eq_ignore_ascii_case("xlsx"))
    {
        return Err("Excel 文件必须使用 .xlsx 扩展名".to_string());
    }
    let group = excel::EXPORT_GROUPS
        .iter()
        .find(|(id, _)| *id == group_id)
        .ok_or_else(|| "未知的导出分组".to_string())?;
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let bytes = excel::export_group_xlsx(&path, group.1)?;
    storage::atomic_write(destination, &bytes)
        .map_err(|e| format!("写出 Excel 失败「{}」: {}", destination.display(), e))?;
    Ok(json!({ "success": true, "filePath": destination_path, "group": group_id }))
}


/// 全部 Excel 分组一次导出为一个 zip（zip 内每个分组一个 xlsx；不支持导入 zip）。
#[tauri::command]
pub(crate) fn export_all_excel_zip(
    state: State<AppState>,
    destination_path: String,
) -> Result<Value, String> {
    let destination = Path::new(&destination_path);
    if !destination
        .extension()
        .and_then(|value| value.to_str())
        .is_some_and(|value| value.eq_ignore_ascii_case("zip"))
    {
        return Err("压缩包必须使用 .zip 扩展名".to_string());
    }
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let bytes = excel::export_all_groups_zip(&path)?;
    storage::atomic_write(destination, &bytes)
        .map_err(|e| format!("写出 zip 失败「{}」: {}", destination.display(), e))?;
    Ok(json!({ "success": true, "filePath": destination_path }))
}

#[tauri::command]
pub(crate) fn list_excel_sheets(source_path: String) -> Result<Value, String> {
    let sheets = excel::list_excel_sheets(&source_path)?;
    serde_json::to_value(sheets).map_err(|e| format!("序列化工作表信息失败: {}", e))
}


#[tauri::command]
pub(crate) fn import_excel_sheets(
    state: State<AppState>,
    source_path: String,
    selections: Vec<Value>,
) -> Result<Value, String> {
    if selections.is_empty() {
        return Err("请至少选择一个要导入的工作表".to_string());
    }
    let mut pairs = Vec::new();
    for selection in selections {
        let name = selection
            .get("name")
            .and_then(Value::as_str)
            .ok_or_else(|| "导入选择缺少工作表名".to_string())?;
        let table = selection
            .get("table")
            .and_then(Value::as_str)
            .ok_or_else(|| "导入选择缺少目标表名".to_string())?;
        pairs.push((name.to_string(), table.to_string()));
    }
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let config = state.config.lock().map_err(|e| e.to_string())?;
    let backup_dir = backup_mgr::get_backup_dir_for_file(&path, &config);
    let count = config.backup_count;
    backup_mgr::do_backup(&path, &backup_dir, "Excel 导入前备份")?;
    let stats = excel::import_sheets_from_xlsx(&path, &source_path, &pairs)?;
    backup_mgr::cleanup_old_backups(&backup_dir, count)?;
    Ok(json!({ "success": true, "stats": stats }))
}


#[tauri::command]
pub(crate) fn export_data_package(
    state: State<AppState>,
    destination_path: String,
    configuration_json: Option<String>,
) -> Result<Value, String> {
    let destination = Path::new(&destination_path);
    if !destination
        .extension()
        .and_then(|value| value.to_str())
        .is_some_and(|value| value.eq_ignore_ascii_case("moldpkg"))
    {
        return Err("完整数据包文件必须使用 .moldpkg 扩展名".to_string());
    }
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let bytes = data_package::export_package(&path, configuration_json.as_deref())?;
    storage::atomic_write(destination, &bytes)
        .map_err(|e| format!("写出完整数据包失败「{}」: {}", destination.display(), e))?;
    Ok(json!({ "success": true, "filePath": destination_path }))
}


/// 导出包装箱标签（每个 row 一个 sheet，A4 竖向 2 个标签并排，含二维码）
#[tauri::command]
pub(crate) fn export_box_label(
    destination_path: String,
    input: excel::BoxLabelInput,
) -> Result<Value, String> {
    let destination = Path::new(&destination_path);
    if !destination
        .extension()
        .and_then(|value| value.to_str())
        .is_some_and(|value| value.eq_ignore_ascii_case("xlsx"))
    {
        return Err("包装箱标签文件必须使用 .xlsx 扩展名".to_string());
    }
    if input.rows.is_empty() {
        return Err("请至少添加一条标签数据".to_string());
    }
    let bytes = excel::export_box_labels(&input)?;
    storage::atomic_write(destination, &bytes)
        .map_err(|e| format!("写出包装箱标签失败「{}」: {}", destination.display(), e))?;
    Ok(json!({ "success": true, "filePath": destination_path, "count": input.rows.len() }))
}


#[tauri::command]
pub(crate) fn import_data_package(state: State<AppState>, source_path: String) -> Result<Value, String> {
    let source = Path::new(&source_path);
    if !source.is_file() {
        return Err(format!("完整数据包不存在「{}」", source.display()));
    }
    if !source
        .extension()
        .and_then(|value| value.to_str())
        .is_some_and(|value| value.eq_ignore_ascii_case("moldpkg"))
    {
        return Err("完整数据包文件必须使用 .moldpkg 扩展名".to_string());
    }
    let bytes = fs::read(source)
        .map_err(|e| format!("读取完整数据包失败「{}」: {}", source.display(), e))?;
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let config = state.config.lock().map_err(|e| e.to_string())?;
    let backup_dir = backup_mgr::get_backup_dir_for_file(&path, &config);
    let count = config.backup_count;
    backup_mgr::do_backup(&path, &backup_dir, "完整数据包导入前备份")?;
    let result = data_package::import_package(&path, &bytes)?;
    backup_mgr::cleanup_old_backups(&backup_dir, count)?;
    Ok(result)
}


#[tauri::command]
pub(crate) fn import_data(state: State<AppState>, data: String) -> Result<Value, String> {
    // 兼容旧入口：解析上传的 Excel 并导入全部可识别工作表
    use base64::Engine;
    let bytes = base64::engine::general_purpose::STANDARD
        .decode(&data)
        .map_err(|e| format!("解析导入文件失败: {}", e))?;
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let config = state.config.lock().map_err(|e| e.to_string())?;
    let backup_dir = backup_mgr::get_backup_dir_for_file(&path, &config);
    let count = config.backup_count;
    let temporary = storage::temporary_path(Path::new(&*path), "xlsx")?;
    fs::write(&temporary, &bytes).map_err(|e| format!("写入导入暂存文件失败: {}", e))?;
    let sheets = excel::list_excel_sheets(&temporary.to_string_lossy())?;
    let pairs: Vec<(String, String)> = sheets
        .into_iter()
        .filter(|info| !info.system_calculated)
        .map(|info| (info.name, info.table))
        .collect();
    backup_mgr::do_backup(&path, &backup_dir, "Excel 导入前备份")?;
    let stats = excel::import_sheets_from_xlsx(&path, &temporary.to_string_lossy(), &pairs)?;
    let _ = fs::remove_file(&temporary);
    backup_mgr::cleanup_old_backups(&backup_dir, count)?;
    Ok(json!({ "success": true, "stats": stats }))
}


#[tauri::command]
pub(crate) fn get_file_path_cmd(state: State<AppState>) -> Result<String, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    Ok(app_config::normalized_string(Path::new(path.as_str())))
}


#[tauri::command]
pub(crate) fn set_file_path(state: State<AppState>, path: String) -> Result<Value, String> {
    let target = Path::new(&path);
    if !target.is_file() {
        return Err(format!("所选数据文件不存在「{}」", path));
    }
    crate::db::ensure_schema_file(&path)?;
    excel::validate_workbook(target)?;

    // 与其他同时读取 file_path/config 的命令保持统一锁顺序，避免反向加锁。
    // 配置文件写入成功前不修改内存状态，写入失败时两者都保持原值。
    let mut file_path = state.file_path.lock().map_err(|e| e.to_string())?;
    let mut config = state.config.lock().map_err(|e| e.to_string())?;
    let config_path = state.config_path.lock().map_err(|e| e.to_string())?;
    let mut next_config = config.clone();
    next_config.file_path = Some(path.clone());
    app_config::save_config(&config_path, &next_config)?;
    *file_path = path.clone();
    *config = next_config;

    Ok(json!({ "success": true, "filePath": path }))
}
