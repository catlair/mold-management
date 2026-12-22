//! 应用配置：Config / AppState、加载保存。
//! 桌面端为纯本地应用：不包含任何云端同步或 AI 配置。
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use crate::storage;


#[derive(Serialize, Deserialize, Clone)]
pub(crate) struct Config {
    pub(crate) file_path: Option<String>,
    #[serde(default = "default_backup_count")]
    pub(crate) backup_count: usize,
    #[serde(default)]
    pub(crate) backup_path: Option<String>,
    #[serde(default)]
    pub(crate) allow_delete: bool,
    /// 离线模式：纯本地版本下无实际作用（历史遗留开关），设置页开关仍可读写。
    #[serde(default)]
    pub(crate) offline_mode: bool,
    #[serde(default = "default_die_machine_types")]
    pub(crate) die_machine_types: Vec<String>,
    #[serde(default = "default_punch_specs")]
    pub(crate) punch_specs: Vec<String>,
}


pub(crate) fn default_backup_count() -> usize {
    10
}


pub(crate) fn default_die_machine_types() -> Vec<String> {
    ["003", "3/16", "1/4", "6R"]
        .into_iter()
        .map(String::from)
        .collect()
}


pub(crate) fn default_punch_specs() -> Vec<String> {
    ["12*15", "14*15", "18*18"]
        .into_iter()
        .map(String::from)
        .collect()
}


pub(crate) struct AppState {
    pub(crate) file_path: Mutex<String>,
    pub(crate) config: Mutex<Config>,
    pub(crate) config_path: Mutex<PathBuf>,
}


pub(crate) fn get_config_path() -> PathBuf {
    // 优先使用用户数据目录（Windows: %APPDATA%\mold-management\config.json），
    // 避免配置文件位于构建目录时被安全软件拦截写入。
    #[cfg(target_os = "windows")]
    {
        if let Some(appdata) = std::env::var_os("APPDATA") {
            let dir = PathBuf::from(appdata).join("mold-management");
            let _ = std::fs::create_dir_all(&dir);
            return dir.join("config.json");
        }
    }
    std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.join("config.json")))
        .unwrap_or_else(|| PathBuf::from("config.json"))
}


/// 从旧位置（exe 同目录 config.json）迁移配置到新位置（用户数据目录）。
pub(crate) fn migrate_legacy_config(new_path: &Path) {
    if new_path.exists() {
        return;
    }
    let legacy = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.join("config.json")));
    if let Some(legacy) = legacy {
        if legacy != new_path && legacy.exists() {
            if let Some(parent) = new_path.parent() {
                let _ = std::fs::create_dir_all(parent);
            }
            let _ = std::fs::copy(&legacy, new_path);
        }
    }
}


/// 规范化路径：消除中间的 `..`/`.` 段（如 `src-tauri/../data` → `data`）。
/// 不依赖文件系统（备份目录可能尚不存在），纯组件级归一化，保持路径语义不变。
/// 只弹出普通目录组件，不会误删根目录/盘符前缀。
pub(crate) fn normalize_path(path: &Path) -> PathBuf {
    use std::path::Component;
    let mut parts: Vec<Component> = Vec::new();
    for component in path.components() {
        match component {
            Component::CurDir => {}
            Component::ParentDir => {
                if parts
                    .last()
                    .is_some_and(|last| matches!(last, Component::Normal(_)))
                {
                    parts.pop();
                }
            }
            other => parts.push(other),
        }
    }
    let mut out = PathBuf::new();
    for (index, component) in parts.iter().enumerate() {
        if index == 0 {
            out = PathBuf::from(component.as_os_str());
        } else {
            out.push(component.as_os_str());
        }
    }
    out
}


/// 离线模式全局开关（历史遗留，纯本地版本下无实际作用）。
pub(crate) static OFFLINE_MODE: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

pub(crate) fn set_offline_mode_enabled(on: bool) {
    OFFLINE_MODE.store(on, std::sync::atomic::Ordering::Relaxed);
}

pub(crate) fn normalized_string(path: &Path) -> String {
    normalize_path(path).to_string_lossy().to_string()
}


pub(crate) fn load_config(config_path: &Path) -> Config {
    if let Ok(content) = fs::read_to_string(config_path) {
        serde_json::from_str::<Config>(&content).unwrap_or(Config {
            file_path: None,
            backup_count: 10,
            backup_path: None,
            allow_delete: false,
            offline_mode: false,
            die_machine_types: default_die_machine_types(),
            punch_specs: default_punch_specs(),
        })
    } else {
        Config {
            file_path: None,
            backup_count: 10,
            backup_path: None,
            allow_delete: false,
            offline_mode: false,
            die_machine_types: default_die_machine_types(),
            punch_specs: default_punch_specs(),
        }
    }
}


pub(crate) fn save_config(config_path: &Path, config: &Config) -> Result<(), String> {
    storage::atomic_write_json(config_path, config)
        .map_err(|e| format!("保存应用配置失败「{}」: {}", config_path.display(), e))
}

