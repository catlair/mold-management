//! 本地备份：索引管理、自动备份/清理/恢复。
use chrono::{Local, NaiveDateTime};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::fs;
use std::path::{Path, PathBuf};
use tauri::State;

use crate::app_config::{self, AppState, Config};
use crate::{backup, db, storage};

#[derive(Serialize, Deserialize, Clone, Debug)]
pub(crate) struct BackupRecord {
    file_path: String,
    backup_time: String,
    backup_reason: String,
    backup_md5: String,
    locked: bool,
}


pub(crate) fn get_backup_index_path(backup_dir: &str) -> PathBuf {
    PathBuf::from(backup_dir).join("backups.json")
}


pub(crate) fn load_backup_index(backup_dir: &str) -> Result<Vec<BackupRecord>, String> {
    let index_path = get_backup_index_path(backup_dir);
    if !index_path.exists() {
        return Ok(Vec::new());
    }
    let content = fs::read_to_string(&index_path)
        .map_err(|e| format!("读取备份索引失败「{}」: {}", index_path.display(), e))?;
    match serde_json::from_str(&content) {
        Ok(records) => Ok(records),
        Err(error) => {
            let damaged_path = index_path.with_file_name(format!(
                "backups-damaged-{}.json",
                Local::now().format("%Y%m%d_%H%M%S")
            ));
            fs::rename(&index_path, &damaged_path).map_err(|rename_error| {
                format!(
                    "备份索引损坏（{}），且无法隔离旧索引「{}」: {}",
                    error,
                    index_path.display(),
                    rename_error
                )
            })?;
            eprintln!(
                "备份索引损坏，已隔离到「{}」并准备从目录重建: {}",
                damaged_path.display(),
                error
            );
            Ok(Vec::new())
        }
    }
}


pub(crate) fn save_backup_index(backup_dir: &str, records: &[BackupRecord]) -> Result<(), String> {
    fs::create_dir_all(backup_dir)
        .map_err(|e| format!("创建备份目录失败「{}」: {}", backup_dir, e))?;
    storage::atomic_write_json(&get_backup_index_path(backup_dir), records)
        .map_err(|e| format!("保存备份索引失败: {}", e))
}


pub(crate) fn backup_time_from_path(path: &Path) -> String {
    let stem = path
        .file_stem()
        .and_then(|value| value.to_str())
        .unwrap_or_default();
    let raw = stem.strip_prefix("mold-backup-").unwrap_or_default();
    NaiveDateTime::parse_from_str(raw, "%Y%m%d_%H%M%S_%3f")
        .map(|value| value.format("%Y-%m-%d %H:%M:%S").to_string())
        .or_else(|_| {
            fs::metadata(path)
                .and_then(|metadata| metadata.modified())
                .map(|modified| {
                    chrono::DateTime::<Local>::from(modified)
                        .format("%Y-%m-%d %H:%M:%S")
                        .to_string()
                })
        })
        .unwrap_or_else(|_| Local::now().format("%Y-%m-%d %H:%M:%S").to_string())
}


pub(crate) fn is_managed_backup_path(path: &Path) -> bool {
    path.is_file()
        && path
            .extension()
            .and_then(|value| value.to_str())
            .is_some_and(|ext| ext.eq_ignore_ascii_case("zip"))
        && path
            .file_stem()
            .and_then(|value| value.to_str())
            .and_then(|name| name.strip_prefix("mold-backup-"))
            .is_some_and(|timestamp| {
                NaiveDateTime::parse_from_str(timestamp, "%Y%m%d_%H%M%S_%3f").is_ok()
            })
}


pub(crate) fn repair_backup_index(backup_dir: &str) -> Result<Vec<BackupRecord>, String> {
    fs::create_dir_all(backup_dir)
        .map_err(|e| format!("创建备份目录失败「{}」: {}", backup_dir, e))?;
    let records = load_backup_index(backup_dir)?;
    let mut actual_files = Vec::new();
    for entry in fs::read_dir(backup_dir)
        .map_err(|e| format!("扫描备份目录失败「{}」: {}", backup_dir, e))?
    {
        let path = entry
            .map_err(|e| format!("读取备份目录项失败: {}", e))?
            .path();
        if is_managed_backup_path(&path) {
            match backup::validate_backup_zip(&path) {
                Ok(()) => actual_files.push(path),
                Err(error) => eprintln!(
                    "发现无法使用的备份 ZIP，已保留文件但不加入索引「{}」: {}",
                    path.display(),
                    error
                ),
            }
        }
    }
    actual_files.sort();
    let mut repaired_records = Vec::with_capacity(actual_files.len());
    for path in actual_files {
        // 索引只保存备份目录实际扫描到的文件，不能通过 JSON 将清理范围扩展到目录外。
        if let Some(existing) = records
            .iter()
            .find(|record| Path::new(&record.file_path) == path)
        {
            if repaired_records
                .iter()
                .any(|record: &BackupRecord| record.file_path == existing.file_path)
            {
                continue;
            }
            repaired_records.push(existing.clone());
        } else {
            repaired_records.push(BackupRecord {
                file_path: path.to_string_lossy().to_string(),
                backup_time: backup_time_from_path(&path),
                backup_reason: "索引自动修复".to_string(),
                backup_md5: String::new(),
                locked: false,
            });
        }
    }
    repaired_records.sort_by(|left, right| left.backup_time.cmp(&right.backup_time));
    save_backup_index(backup_dir, &repaired_records)?;
    Ok(repaired_records)
}


pub(crate) fn attachment_dir_for_data(file_path: &str) -> Result<PathBuf, String> {
    Path::new(file_path)
        .parent()
        .map(|parent| parent.join("attachments"))
        .ok_or_else(|| "无法确定附件数据目录".to_string())
}


pub(crate) fn collect_files(directory: &Path, files: &mut Vec<PathBuf>) -> Result<(), String> {
    if !directory.exists() {
        return Ok(());
    }
    for entry in fs::read_dir(directory).map_err(|e| format!("读取目录失败: {}", e))? {
        let path = entry.map_err(|e| format!("读取目录项失败: {}", e))?.path();
        if path.is_dir() {
            collect_files(&path, files)?;
        } else if path.is_file() {
            files.push(path);
        }
    }
    Ok(())
}


pub(crate) fn dataset_md5(file_path: &str) -> Result<String, String> {
    use md5::{Digest, Md5};
    let mut hasher = Md5::new();
    hasher.update(b"mold-management-dataset-v2\0");
    hasher.update(db::content_sha256(file_path)?.as_bytes());

    let attachment_dir = attachment_dir_for_data(file_path)?;
    let mut files = Vec::new();
    collect_files(&attachment_dir, &mut files)?;
    files.sort();
    for path in files {
        if let Ok(relative) = path.strip_prefix(&attachment_dir) {
            hasher.update(relative.to_string_lossy().replace('\\', "/").as_bytes());
            hasher.update([0]);
        }
        let bytes = fs::read(&path)
            .map_err(|e| format!("读取附件备份内容失败 {}: {}", path.display(), e))?;
        hasher.update((bytes.len() as u64).to_le_bytes());
        hasher.update(&bytes);
    }
    Ok(format!("{:x}", hasher.finalize()))
}


pub(crate) fn do_backup(file_path: &str, backup_dir: &str, reason: &str) -> Result<String, String> {
    if !Path::new(file_path).exists() {
        return Err(format!("数据文件不存在: {}", file_path));
    }

    // 确保备份目录存在
    fs::create_dir_all(backup_dir).map_err(|e| format!("创建备份目录失败: {}", e))?;
    if !Path::new(backup_dir).exists() {
        return Err(format!("备份目录创建失败: {}", backup_dir));
    }

    let current_md5 = dataset_md5(file_path)?;

    // 只与最近一次新版备份比较；数据回到早期状态时仍会创建新的当前快照。
    let records = repair_backup_index(backup_dir)?;
    if records
        .last()
        .is_some_and(|record| !record.backup_md5.is_empty() && record.backup_md5 == current_md5)
    {
        return Ok(String::new());
    }

    let now = Local::now();
    let backup_name = format!("mold-backup-{}.zip", now.format("%Y%m%d_%H%M%S_%3f"));
    let backup_file = PathBuf::from(backup_dir).join(&backup_name);
    let created_at = now.format("%Y-%m-%d %H:%M:%S").to_string();
    let bytes = backup::create_backup_zip(file_path, reason, &created_at)?;
    storage::atomic_write(&backup_file, &bytes)?;

    // 备份 ZIP 完整落盘后再写入索引。
    let mut new_records = records;
    new_records.push(BackupRecord {
        file_path: backup_file.to_string_lossy().to_string(),
        backup_time: created_at,
        backup_reason: reason.to_string(),
        backup_md5: current_md5,
        locked: false,
    });
    if let Err(error) = save_backup_index(backup_dir, &new_records) {
        let _ = fs::remove_file(&backup_file);
        return Err(error);
    }

    Ok(backup_file.to_string_lossy().to_string())
}


pub(crate) fn cleanup_old_backups(backup_dir: &str, keep_count: usize) -> Result<(), String> {
    let mut records = repair_backup_index(backup_dir)?;

    // 统计未锁定的记录
    let unlocked: Vec<usize> = records
        .iter()
        .enumerate()
        .filter(|(_, r)| !r.locked)
        .map(|(i, _)| i)
        .collect();

    // 如果未锁定的数量超过保留数，删除最早的
    if unlocked.len() > keep_count {
        let to_remove = unlocked.len() - keep_count;
        let mut remove_indices: Vec<usize> = unlocked.into_iter().take(to_remove).collect();
        remove_indices.sort_by(|a, b| b.cmp(a)); // 从后往前删

        for idx in remove_indices {
            let record = &records[idx];
            let backup_file = Path::new(&record.file_path);
            if let Err(e) = fs::remove_file(backup_file) {
                // 单个过期备份清理失败（如安全软件拒绝访问）不影响主流程：
                // 仍把记录从索引中移除，下次备份时再尝试清理。
                eprintln!(
                    "清理过期备份失败「{}」: {}（将留待后续清理）",
                    backup_file.display(),
                    e
                );
            }
            records.remove(idx);
        }

        save_backup_index(backup_dir, &records)?;
    }
    Ok(())
}


#[tauri::command]
pub(crate) fn list_backups(state: State<AppState>) -> Result<Value, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let config = state.config.lock().map_err(|e| e.to_string())?;
    let backup_dir = get_backup_dir_for_file(&path, &config);
    let records = repair_backup_index(&backup_dir)?;
    serde_json::to_value(records).map_err(|e| format!("序列化备份记录失败: {}", e))
}


#[tauri::command]
pub(crate) fn toggle_backup_lock(state: State<AppState>, index: usize) -> Result<Value, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let config = state.config.lock().map_err(|e| e.to_string())?;
    let backup_dir = get_backup_dir_for_file(&path, &config);
    let mut records = repair_backup_index(&backup_dir)?;
    if index < records.len() {
        records[index].locked = !records[index].locked;
        save_backup_index(&backup_dir, &records)?;
        Ok(json!({ "success": true, "locked": records[index].locked }))
    } else {
        Err("无效的索引".to_string())
    }
}


pub(crate) fn get_backup_dir_for_file(file_path: &str, config: &Config) -> String {
    // 优先使用用户配置的备份路径
    if let Some(ref custom) = config.backup_path {
        if !custom.is_empty() {
            return app_config::normalized_string(Path::new(custom));
        }
    }
    // 没配置则用数据文件同级 backups 目录
    Path::new(file_path)
        .parent()
        .map(|p| app_config::normalized_string(&p.join("backups")))
        .unwrap_or_else(default_backup_dir)
}


#[tauri::command]
pub(crate) fn backup_data(state: State<AppState>) -> Result<Value, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let config = state.config.lock().map_err(|e| e.to_string())?;
    let backup_dir = get_backup_dir_for_file(&path, &config);
    let count = config.backup_count;
    let backup_file = do_backup(&path, &backup_dir, "手动备份")?;
    cleanup_old_backups(&backup_dir, count)?;
    if backup_file.is_empty() {
        Ok(json!({ "success": true, "skipped": true, "message": "文件内容未变化，跳过备份" }))
    } else {
        Ok(json!({ "success": true, "backupPath": backup_file }))
    }
}


#[tauri::command]
pub(crate) fn get_backup_config(state: State<AppState>) -> Result<Value, String> {
    let path = state.file_path.lock().map_err(|e| e.to_string())?;
    let config = state.config.lock().map_err(|e| e.to_string())?;
    let backup_dir = get_backup_dir_for_file(&path, &config);
    let default_dir = Path::new(&*path)
        .parent()
        .map(|parent| parent.join("backups").to_string_lossy().to_string())
        .unwrap_or_else(default_backup_dir);
    Ok(json!({
        "backupCount": config.backup_count,
        "backupPath": config.backup_path,
        "defaultBackupDir": default_dir,
        "effectiveBackupDir": backup_dir,
    }))
}


#[tauri::command]
pub(crate) fn set_backup_config(
    state: State<AppState>,
    backup_count: usize,
    backup_path: Option<String>,
) -> Result<Value, String> {
    if !(1..=100).contains(&backup_count) {
        return Err("备份保留数量必须在 1 到 100 之间".to_string());
    }
    let mut config = state.config.lock().map_err(|e| e.to_string())?;
    let previous_count = config.backup_count;
    let previous_path = config.backup_path.clone();
    config.backup_count = backup_count;
    config.backup_path = backup_path;
    let config_path = state.config_path.lock().map_err(|e| e.to_string())?;
    if let Err(error) = app_config::save_config(&config_path, &config) {
        config.backup_count = previous_count;
        config.backup_path = previous_path;
        return Err(error);
    }
    Ok(json!({ "success": true }))
}


#[tauri::command]
pub(crate) fn restore_backup(state: State<AppState>, backup_path: String) -> Result<Value, String> {
    let backup_file = Path::new(&backup_path);
    if !backup_file.is_file() {
        return Err("备份文件不存在".to_string());
    }
    backup::validate_backup_zip(backup_file)?;

    let file_path = state.file_path.lock().map_err(|e| e.to_string())?;
    let config = state.config.lock().map_err(|e| e.to_string())?;
    let backup_dir = get_backup_dir_for_file(&file_path, &config);
    do_backup(&file_path, &backup_dir, "恢复前备份")?;

    let attachments_restored = backup::restore_backup_zip(backup_file, &file_path)?;
    Ok(json!({
        "success": true,
        "attachmentsRestored": attachments_restored,
        "message": if attachments_restored {
            "数据与附件已从 ZIP 备份同步恢复"
        } else {
            "备份没有附件快照，已保留当前附件"
        }
    }))
}


pub(crate) fn default_backup_dir() -> String {
    // 优先使用 exe 同级的 data/backups 目录
    if let Ok(exe_path) = std::env::current_exe() {
        if let Some(exe_dir) = exe_path.parent() {
            let backup_dir = exe_dir.join("data").join("backups");
            return backup_dir.to_string_lossy().to_string();
        }
    }
    // 回退到当前工作目录
    std::env::current_dir()
        .map(|d| d.join("data").join("backups").to_string_lossy().to_string())
        .unwrap_or_else(|_| "./data/backups".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_millisecond_zip_backup_names_are_managed() {
        let root =
            std::env::temp_dir().join(format!("mold-backup-name-test-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&root).unwrap();
        let current = root.join("mold-backup-20260803_204014_123.zip");
        let legacy_seconds = root.join("mold-backup-20260803_204014.zip");
        let legacy_old_format = root.join("mold-data-backup-20260803_204014_123.xlsx");
        fs::write(&current, b"current").unwrap();
        fs::write(&legacy_seconds, b"legacy").unwrap();
        fs::write(&legacy_old_format, b"legacy").unwrap();

        assert!(is_managed_backup_path(&current));
        assert!(!is_managed_backup_path(&legacy_seconds));
        assert!(!is_managed_backup_path(&legacy_old_format));
        fs::remove_dir_all(root).unwrap();
    }
}
