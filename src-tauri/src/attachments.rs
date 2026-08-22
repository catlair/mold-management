use crate::{excel, storage};
use base64::Engine;
use chrono::Local;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::fs;
use std::path::{Path, PathBuf};
use uuid::Uuid;

const MAX_ATTACHMENT_BYTES: u64 = 50 * 1024 * 1024;
const ALLOWED_EXTENSIONS: &[&str] = &["png", "jpg", "jpeg", "webp", "gif", "pdf"];
const MAX_ATTACHMENT_FILE_NAME: usize = 160;
const SCREW_SPEC_SHEET: &str = "螺丝规格表";

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScrewAttachment {
    pub id: String,
    pub screw_spec_id: String,
    pub display_name: String,
    pub file_name: String,
    pub mime_type: String,
    pub size: u64,
    pub relative_path: String,
    #[serde(default)]
    pub annotations: Vec<Value>,
    #[serde(default)]
    pub sort_order: usize,
    pub created_at: String,
    pub updated_at: String,
}

fn attachment_root(data_file_path: &str) -> Result<PathBuf, String> {
    let parent = Path::new(data_file_path)
        .parent()
        .ok_or_else(|| "无法确定数据文件目录".to_string())?;
    Ok(parent.join("attachments"))
}

pub fn root_path(data_file_path: &str) -> Result<PathBuf, String> {
    attachment_root(data_file_path)
}

fn index_path(root: &Path) -> PathBuf {
    root.join("index.json")
}

fn load_index(root: &Path) -> Result<Vec<ScrewAttachment>, String> {
    let path = index_path(root);
    if !path.exists() {
        return Ok(Vec::new());
    }
    let content = fs::read_to_string(&path).map_err(|e| format!("读取附件索引失败: {e}"))?;
    serde_json::from_str(&content).map_err(|e| format!("解析附件索引失败: {e}"))
}

pub fn validate_root(root: &Path) -> Result<(), String> {
    if !root.exists() {
        return Ok(());
    }
    if !root.is_dir() {
        return Err(format!("附件路径不是目录「{}」", root.display()));
    }
    let attachments = load_index(root)?;
    for attachment in &attachments {
        // 云端同步来的条目文件采用懒下载，首次打开前不在盘上是正常状态，跳过；
        // 但路径越界（索引被注入了 ../ 之类）仍是硬错误。
        match resolve_stored_path(root, &attachment.relative_path) {
            Ok(_) => {}
            Err(reason) if reason.contains("不存在") => continue,
            Err(error) => {
                return Err(format!(
                    "附件索引记录无效「{}」: {}",
                    attachment.display_name, error
                ))
            }
        }
    }
    Ok(())
}

pub fn count_index_entries(root: &Path) -> Result<usize, String> {
    Ok(load_index(root)?.len())
}

fn save_index(root: &Path, attachments: &[ScrewAttachment]) -> Result<(), String> {
    fs::create_dir_all(root).map_err(|e| format!("创建附件目录失败: {e}"))?;
    storage::atomic_write_json(&index_path(root), attachments)
        .map_err(|e| format!("保存附件索引失败: {e}"))
}

fn safe_segment(value: &str) -> String {
    let sanitized: String = value
        .chars()
        .map(|ch| {
            if ch.is_ascii_alphanumeric() || ch == '-' || ch == '_' {
                ch
            } else {
                '_'
            }
        })
        .collect();
    if sanitized.is_empty() {
        "unknown".to_string()
    } else {
        sanitized
    }
}

/// 生成可读附件文件名：螺丝ID_螺丝名_设置的名称[.扩展名]。
/// 清洗 Windows 非法字符、限制总长度；供导入、改名和备份打包共用。
pub(crate) fn build_attachment_file_name(
    screw_id: &str,
    screw_name: &str,
    display_name: &str,
    extension: Option<&str>,
) -> String {
    let id_part = sanitize_name_part(screw_id, 40);
    let name_part = sanitize_name_part(screw_name, 60);
    let display_part = sanitize_name_part(display_name, 80);
    let mut name = format!("{}_{}_{}", id_part, name_part, display_part);
    if Path::new(&display_part).extension().is_none() {
        if let Some(ext) = extension.filter(|value| !value.is_empty()) {
            name.push('.');
            name.push_str(&sanitize_name_part(ext, 10));
        }
    }
    truncate_file_name(&name, MAX_ATTACHMENT_FILE_NAME)
}

fn sanitize_name_part(value: &str, limit: usize) -> String {
    let cleaned: String = value
        .chars()
        .map(|ch| match ch {
            '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' | '\0' => '_',
            _ => ch,
        })
        .collect();
    let trimmed = cleaned.trim().trim_end_matches('.').to_string();
    if trimmed.is_empty() {
        "unknown".to_string()
    } else {
        trimmed.chars().take(limit).collect()
    }
}

fn truncate_file_name(name: &str, limit: usize) -> String {
    if name.chars().count() <= limit {
        return name.to_string();
    }
    let extension = Path::new(name)
        .extension()
        .and_then(|value| value.to_str())
        .map(|value| format!(".{}", value))
        .unwrap_or_default();
    let keep = limit.saturating_sub(extension.chars().count());
    let head: String = name.chars().take(keep).collect();
    format!("{}{}", head.trim_end_matches('.'), extension)
}

/// 同一目录内重名时追加序号（保持扩展名）。
fn unique_stored_name(base: &str, used: &std::collections::HashSet<String>) -> String {
    if !used.contains(base) {
        return base.to_string();
    }
    let (stem, extension) = match base.rfind('.') {
        Some(index) if index > 0 => {
            let (head, tail) = base.split_at(index);
            (head.to_string(), tail.to_string())
        }
        _ => (base.to_string(), String::new()),
    };
    let mut counter = 1;
    loop {
        let candidate = if extension.is_empty() {
            format!("{} ({})", stem, counter)
        } else {
            format!("{} ({}){}", stem, counter, extension)
        };
        if !used.contains(&candidate) {
            return candidate;
        }
        counter += 1;
    }
}

/// 查询螺丝规格名；查询失败（测试数据或螺丝已删除）时回退为螺丝 ID。
fn screw_display_name(data_file_path: &str, screw_spec_id: &str) -> String {
    excel::get_by_id(data_file_path, SCREW_SPEC_SHEET, screw_spec_id)
        .ok()
        .flatten()
        .and_then(|row| row.get("name").cloned())
        .filter(|value| !value.trim().is_empty())
        .unwrap_or_else(|| screw_spec_id.to_string())
}

fn mime_type(extension: &str) -> &'static str {
    match extension {
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "webp" => "image/webp",
        "gif" => "image/gif",
        "pdf" => "application/pdf",
        _ => "application/octet-stream",
    }
}

fn resolve_stored_path(root: &Path, relative_path: &str) -> Result<PathBuf, String> {
    let candidate = root.join(relative_path);
    let canonical_root = root.canonicalize().unwrap_or_else(|_| root.to_path_buf());
    let canonical_candidate = candidate
        .canonicalize()
        .map_err(|_| "附件文件不存在".to_string())?;
    if !canonical_candidate.starts_with(canonical_root) {
        return Err("附件路径无效".to_string());
    }
    Ok(canonical_candidate)
}

pub fn list(data_file_path: &str, screw_spec_id: &str) -> Result<Vec<ScrewAttachment>, String> {
    let root = attachment_root(data_file_path)?;
    let mut items: Vec<_> = load_index(&root)?
        .into_iter()
        .filter(|item| item.screw_spec_id == screw_spec_id)
        .collect();
    items.sort_by_key(|item| item.sort_order);
    Ok(items)
}

pub fn counts(data_file_path: &str) -> Result<std::collections::HashMap<String, usize>, String> {
    let root = attachment_root(data_file_path)?;
    let mut result = std::collections::HashMap::new();
    for item in load_index(&root)? {
        *result.entry(item.screw_spec_id).or_insert(0) += 1;
    }
    Ok(result)
}

/// 读取全部附件元数据（备份/数据包打包时用于生成可读条目名）。
pub fn load_all(data_file_path: &str) -> Result<Vec<ScrewAttachment>, String> {
    let root = attachment_root(data_file_path)?;
    load_index(&root)
}

pub fn import(
    data_file_path: &str,
    screw_spec_id: &str,
    source_path: &str,
) -> Result<ScrewAttachment, String> {
    if screw_spec_id.trim().is_empty() {
        return Err("请先保存螺丝规格，再添加附件".to_string());
    }

    let source = Path::new(source_path);
    if !source.is_file() {
        return Err("所选附件不存在".to_string());
    }
    let extension = source
        .extension()
        .and_then(|value| value.to_str())
        .map(|value| value.to_ascii_lowercase())
        .ok_or_else(|| "无法识别附件类型".to_string())?;
    if !ALLOWED_EXTENSIONS.contains(&extension.as_str()) {
        return Err("仅支持 PNG、JPG、WEBP、GIF 和 PDF 文件".to_string());
    }
    let metadata = fs::metadata(source).map_err(|e| format!("读取附件信息失败: {e}"))?;
    if metadata.len() > MAX_ATTACHMENT_BYTES {
        return Err("单个附件不能超过 50MB".to_string());
    }

    let root = attachment_root(data_file_path)?;
    let screw_dir_name = safe_segment(screw_spec_id);
    let screw_dir = root.join(&screw_dir_name);
    fs::create_dir_all(&screw_dir).map_err(|e| format!("创建附件目录失败: {e}"))?;

    let file_name = source
        .file_name()
        .and_then(|value| value.to_str())
        .unwrap_or("附件")
        .to_string();
    let mut index = load_index(&root)?;
    let screw_name = screw_display_name(data_file_path, screw_spec_id);
    let base_name =
        build_attachment_file_name(screw_spec_id, &screw_name, &file_name, Some(&extension));
    let used: std::collections::HashSet<String> = index
        .iter()
        .filter(|item| item.screw_spec_id == screw_spec_id)
        .filter_map(|item| item.relative_path.rsplit('/').next())
        .map(|value| value.to_string())
        .collect();
    let stored_name = unique_stored_name(&base_name, &used);

    let id = Uuid::new_v4().to_string();
    let target = screw_dir.join(&stored_name);
    fs::copy(source, &target).map_err(|e| format!("复制附件失败: {e}"))?;

    let now = Local::now().format("%Y-%m-%d %H:%M:%S").to_string();
    let sort_order = index
        .iter()
        .filter(|item| item.screw_spec_id == screw_spec_id)
        .count();
    let attachment = ScrewAttachment {
        id,
        screw_spec_id: screw_spec_id.to_string(),
        display_name: file_name.clone(),
        file_name,
        mime_type: mime_type(&extension).to_string(),
        size: metadata.len(),
        relative_path: format!("{}/{}", screw_dir_name, stored_name),
        annotations: Vec::new(),
        sort_order,
        created_at: now.clone(),
        updated_at: now,
    };
    index.push(attachment.clone());
    save_index(&root, &index)?;
    // Supabase Storage 云端化（保留本地副本）：上传二进制 + 推送元数据。
    if let Ok(bytes) = fs::read(&target) {
        if let Err(e) = crate::supabase::sync_attachment(&attachment, &bytes) {
            eprintln!("Supabase 上传附件失败(「{}」): {}", attachment.file_name, e);
        }
    }
    Ok(attachment)
}

/// 解析两端时间戳为可比时间：云端 RFC3339（带时区）或本地 "%Y-%m-%d %H:%M:%S"（本机时区墙钟）。
fn parse_ts(value: &str) -> Option<chrono::DateTime<chrono::Local>> {
    let value = value.trim();
    if value.is_empty() {
        return None;
    }
    if let Ok(dt) = chrono::DateTime::parse_from_rfc3339(value) {
        return Some(dt.with_timezone(&chrono::Local));
    }
    if let Ok(naive) = chrono::NaiveDateTime::parse_from_str(value, "%Y-%m-%d %H:%M:%S") {
        use chrono::TimeZone;
        return chrono::Local.from_local_datetime(&naive).single();
    }
    None
}

/// 任意一端时间戳规范化为 RFC3339（推送云端用）；解析失败取当前时间。
pub fn rfc3339_or_now(value: &str) -> String {
    parse_ts(value)
        .map(|dt| dt.to_rfc3339())
        .unwrap_or_else(|| chrono::Local::now().to_rfc3339())
}

/// 云端 attachments_meta 行（camelCase）转本地结构。字段缺失/非法的行跳过（返回 None）。
fn cloud_meta_to_attachment(meta: &Value) -> Option<ScrewAttachment> {
    let id = meta.get("id").and_then(Value::as_str)?.trim().to_string();
    let screw_spec_id = meta
        .get("screwSpecId")
        .and_then(Value::as_str)?
        .trim()
        .to_string();
    if id.is_empty() || screw_spec_id.is_empty() {
        return None;
    }
    let relative_path = meta
        .get("relativePath")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    // 云端 relativePath 缺失时按两端统一的 Storage 路径规则推导（{螺丝ID}/{附件ID}）
    let relative_path = if relative_path.is_empty() {
        format!("{}/{}", screw_spec_id, id)
    } else {
        relative_path
    };
    Some(ScrewAttachment {
        id,
        screw_spec_id,
        display_name: meta.get("displayName").and_then(Value::as_str).unwrap_or_default().to_string(),
        file_name: meta.get("fileName").and_then(Value::as_str).unwrap_or_default().to_string(),
        mime_type: meta.get("mimeType").and_then(Value::as_str).unwrap_or_default().to_string(),
        size: meta.get("size").and_then(Value::as_u64).unwrap_or(0),
        relative_path,
        annotations: meta.get("annotations").and_then(Value::as_array).cloned().unwrap_or_default(),
        sort_order: meta.get("sortOrder").and_then(Value::as_u64).unwrap_or(0) as usize,
        created_at: meta.get("createdAt").and_then(Value::as_str).unwrap_or_default().to_string(),
        // 云端列为 snake_case 的 updated_at（建表历史遗留，其余列 camelCase）
        updated_at: meta
            .get("updated_at")
            .or_else(|| meta.get("updatedAt"))
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string(),
    })
}

/// cloud_seen_ids.json：上次成功同步时云端见过的附件 id 集合（删除传播的依据）。
fn seen_ids_path(root: &Path) -> PathBuf {
    root.join("cloud_seen_ids.json")
}

fn load_seen_ids(root: &Path) -> std::collections::HashSet<String> {
    fs::read_to_string(seen_ids_path(root))
        .ok()
        .and_then(|text| serde_json::from_str::<Vec<String>>(&text).ok())
        .map(|ids| ids.into_iter().collect())
        .unwrap_or_default()
}

fn save_seen_ids(root: &Path, ids: &std::collections::HashSet<String>) {
    let list: Vec<&String> = ids.iter().collect();
    if let Ok(text) = serde_json::to_string_pretty(&list) {
        let _ = fs::write(seen_ids_path(root), text);
    }
}

/// 把云端附件元数据合并进本地 index.json（完整双向一致性）：
///   * 新增：本地不存在的 id → 加入（PWA/其他端上传，文件打开时懒下载）；
///   * 更新：updated_at 新者胜（跨端重命名/标注/排序以最后修改为准；解析不了视为最旧；
///     相等保留本地，避免每次同步无谓覆盖）。文件不动——重命名只改元数据；
///   * 删除传播：上次同步在云端见过、这次消失 → 本地删除条目+文件。
///     安全性：本地新建未推送的 id 从未进过 seen 集合，不会被误删；
///     本地删除走「云端先行」，失败即中止本地删除，不存在"本地已删云端还在"的复活窗口。
pub fn merge_cloud_meta(
    data_file_path: &str,
    metas: &[Value],
) -> Result<(usize, usize, usize), String> {
    let root = attachment_root(data_file_path)?;
    validate_root(&root)?;
    let mut index = load_index(&root)?;
    let prev_seen = load_seen_ids(&root);

    let cloud: Vec<ScrewAttachment> = metas
        .iter()
        .filter_map(cloud_meta_to_attachment)
        .collect();
    let cloud_ids: std::collections::HashSet<String> =
        cloud.iter().map(|att| att.id.clone()).collect();

    // 删除传播：
    //   * 上次见过且这次消失 → 删（正常传播）；
    //   * att- 前缀（PWA/云端出身的 id，PC 生成的是 UUID）且云端没有 → 删——
    //     覆盖 seen 机制建立之前并入的旧幽灵行（它们从未进过 seen 集合，
    //     云端删除永远传不进来）；PC 出身的行不适用此规则，未推送的新建附件安全。
    let mut removed = 0usize;
    let mut doomed: std::collections::HashSet<String> = std::collections::HashSet::new();
    index.retain(|item| {
        let should_delete = !cloud_ids.contains(&item.id)
            && (prev_seen.contains(&item.id) || item.id.starts_with("att-"));
        if should_delete {
            if let Ok(path) = resolve_stored_path(&root, &item.relative_path) {
                let _ = fs::remove_file(path);
            }
            doomed.insert(item.id.clone());
            removed += 1;
            false
        } else {
            true
        }
    });

    // 新增 / 更新（新者胜）
    let mut added = 0usize;
    let mut updated = 0usize;
    for att in cloud {
        match index.iter().position(|item| item.id == att.id) {
            None => {
                index.push(att);
                added += 1;
            }
            Some(pos) => {
                let cloud_newer = match (parse_ts(&att.updated_at), parse_ts(&index[pos].updated_at))
                {
                    (Some(c), Some(l)) => c > l,
                    (Some(_), None) => true,
                    _ => false,
                };
                if cloud_newer {
                    index[pos] = att;
                    updated += 1;
                }
            }
        }
    }

    if added + updated + removed > 0 {
        save_index(&root, &index)?;
    }
    // 与云端对齐后记录本次见到的 id 集合；本地新建未推送的 id 不在其中，
    // 因此即便云端一直没有它，也不会在后续同步中被当作"云端已删除"误删
    let _ = doomed;
    save_seen_ids(&root, &cloud_ids);
    Ok((added, updated, removed))
}

/// 本地文件缺失时从云端 Storage 下载并落盘（懒下载：附件首次打开时才拉二进制）。
fn download_to_local(root: &Path, attachment: &ScrewAttachment) -> Result<(), String> {
    let Some(client) = crate::supabase::global() else {
        return Err("云端未配置，无法下载附件".into());
    };
    if !client.is_configured() {
        return Err("云端未配置，无法下载附件".into());
    }
    let bytes = client
        .download_attachment(&attachment.screw_spec_id, &attachment.id)
        .map_err(|e| format!("从云端下载附件失败: {e}"))?;
    let path = root.join(&attachment.relative_path);
    // 安全校验：落盘路径必须仍在附件根目录内（relative_path 来自云端数据）
    let canonical_root = root.canonicalize().unwrap_or_else(|_| root.to_path_buf());
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("创建附件目录失败: {e}"))?;
    }
    let canonical_parent = path
        .parent()
        .and_then(|p| p.canonicalize().ok())
        .ok_or_else(|| "附件路径无效".to_string())?;
    if !canonical_parent.starts_with(&canonical_root) {
        return Err("附件路径无效".to_string());
    }
    fs::write(&path, &bytes).map_err(|e| format!("保存附件失败: {e}"))?;
    Ok(())
}

pub fn read_content(data_file_path: &str, attachment_id: &str) -> Result<Value, String> {
    let root = attachment_root(data_file_path)?;
    let index = load_index(&root)?;
    let attachment = index
        .into_iter()
        .find(|item| item.id == attachment_id)
        .ok_or_else(|| "附件记录不存在".to_string())?;
    let path = resolve_stored_path(&root, &attachment.relative_path)
        .or_else(|_| {
            // 本地文件缺失：云端同步来的条目首次打开，懒下载后重试
            download_to_local(&root, &attachment)?;
            resolve_stored_path(&root, &attachment.relative_path)
        })?;
    let bytes = fs::read(path).map_err(|e| format!("读取附件失败: {e}"))?;
    let data = base64::engine::general_purpose::STANDARD.encode(bytes);
    Ok(json!({ "attachment": attachment, "data": data }))
}

pub fn update(
    data_file_path: &str,
    attachment_id: &str,
    display_name: Option<String>,
    annotations: Option<Vec<Value>>,
    sort_order: Option<usize>,
) -> Result<ScrewAttachment, String> {
    let root = attachment_root(data_file_path)?;
    let mut index = load_index(&root)?;
    let Some(position) = index.iter().position(|item| item.id == attachment_id) else {
        return Err("附件记录不存在".to_string());
    };
    let mut renamed = false;
    let mut previous_relative_path: Option<String> = None;
    let mut renamed_from: Option<PathBuf> = None;
    let mut renamed_to: Option<PathBuf> = None;

    if let Some(ref name) = display_name {
        let trimmed = name.trim();
        if trimmed.is_empty() {
            return Err("附件名称不能为空".to_string());
        }
        let current = &index[position];
        let current_display = current.display_name.clone();
        let current_relative = current.relative_path.clone();
        let current_screw = current.screw_spec_id.clone();
        if trimmed != current_display {
            // 设置名称变化时同步重命名物理文件，保持「螺丝ID_螺丝名_设置名」一致。
            let extension = Path::new(&current_relative)
                .extension()
                .and_then(|value| value.to_str())
                .map(|value| value.to_string());
            let screw_name = screw_display_name(data_file_path, &current_screw);
            let base_name = build_attachment_file_name(
                &current_screw,
                &screw_name,
                trimmed,
                extension.as_deref(),
            );
            let used: std::collections::HashSet<String> = index
                .iter()
                .enumerate()
                .filter(|(candidate_index, candidate)| {
                    *candidate_index != position && candidate.screw_spec_id == current_screw
                })
                .filter_map(|(_, candidate)| candidate.relative_path.rsplit('/').next())
                .map(|value| value.to_string())
                .collect();
            let stored_name = unique_stored_name(&base_name, &used);
            let old_path = resolve_stored_path(&root, &current_relative)?;
            let dir = current_relative.split('/').next().unwrap_or("attachments");
            let new_relative = format!("{}/{}", dir, stored_name);
            let new_path = root.join(&new_relative);
            fs::rename(&old_path, &new_path).map_err(|e| format!("重命名附件文件失败: {e}"))?;
            renamed = true;
            previous_relative_path = Some(current_relative);
            renamed_from = Some(old_path);
            renamed_to = Some(new_path);
        }
    }

    let item = &mut index[position];
    if let Some(ref name) = display_name {
        item.display_name = name.trim().to_string();
    }
    if let Some(value) = annotations {
        item.annotations = value;
    }
    if let Some(value) = sort_order {
        item.sort_order = value;
    }
    item.updated_at = Local::now().format("%Y-%m-%d %H:%M:%S").to_string();
    if renamed {
        item.relative_path = renamed_to
            .as_ref()
            .and_then(|path| path.file_name())
            .and_then(|value| value.to_str())
            .map(|file_name| {
                let dir = previous_relative_path
                    .as_deref()
                    .and_then(|value| value.split('/').next())
                    .unwrap_or("attachments");
                format!("{}/{}", dir, file_name)
            })
            .unwrap_or_default();
    }
    let result = item.clone();
    if let Err(error) = save_index(&root, &index) {
        // 索引写入失败时回滚文件重命名，避免索引指向不存在的文件。
        if renamed {
            if let (Some(from), Some(to)) = (renamed_from, renamed_to) {
                let _ = fs::rename(&to, &from);
            }
        }
        return Err(error);
    }
    // 元数据变化时重推云端 attachments_meta（Storage 对象按 id 定位，无需重传二进制）。
    if let Err(e) = crate::supabase::push_meta_change(&result) {
        eprintln!("Supabase 更新附件元数据失败: {}", e);
    }
    Ok(result)
}

pub fn delete(data_file_path: &str, attachment_id: &str) -> Result<bool, String> {
    let root = attachment_root(data_file_path)?;
    let mut index = load_index(&root)?;
    let Some(position) = index.iter().position(|item| item.id == attachment_id) else {
        return Ok(false);
    };
    let item = index.remove(position);
    let screw_id = item.screw_spec_id.clone();
    let att_id = item.id.clone();
    // 云端先行：先删 Storage 对象 + 元数据，成功后才动本地。
    // 若本地先删而云端删除失败，下次同步会把云端残留条目"复活"回本地。
    // 云端无此行时删除亦视为成功（本地新建未推送/他人已删均兼容）；云端未配置亦放行（纯本地）。
    if let Err(e) = crate::supabase::remove_attachment(&screw_id, &att_id) {
        index.insert(position, item);
        return Err(format!("云端删除附件失败，本地已保留: {}", e));
    }
    if let Ok(path) = resolve_stored_path(&root, &item.relative_path) {
        fs::remove_file(path).map_err(|e| format!("删除附件失败: {e}"))?;
    }
    save_index(&root, &index)?;
    Ok(true)
}

pub fn delete_for_screw(data_file_path: &str, screw_spec_id: &str) -> Result<(), String> {
    let root = attachment_root(data_file_path)?;
    let mut index = load_index(&root)?;
    let removed: Vec<_> = index
        .iter()
        .filter(|item| item.screw_spec_id == screw_spec_id)
        .cloned()
        .collect();
    // 云端先行：批量删除该螺丝的附件对象 + 元数据，全部成功才动本地
    // （本地先行会在云端删除失败时被下次同步"复活"，见 delete() 同理）。
    for item in &removed {
        if let Err(e) = crate::supabase::remove_attachment(screw_spec_id, &item.id) {
            return Err(format!(
                "云端删除附件「{}」失败，本地已保留（其余附件未继续删除）: {}",
                item.file_name, e
            ));
        }
    }
    index.retain(|item| item.screw_spec_id != screw_spec_id);
    for item in &removed {
        if let Ok(path) = resolve_stored_path(&root, &item.relative_path) {
            let _ = fs::remove_file(path);
        }
    }
    save_index(&root, &index)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use base64::Engine;
    use serde_json::json;

    fn test_paths(label: &str) -> (PathBuf, PathBuf) {
        let root =
            std::env::temp_dir().join(format!("mold-attachment-test-{}-{}", label, Uuid::new_v4()));
        fs::create_dir_all(&root).unwrap();
        (root.join("mold-data.xlsx"), root)
    }

    #[test]
    fn attachment_lifecycle_preserves_original_and_metadata() {
        let (data_file, root) = test_paths("lifecycle");
        fs::write(&data_file, b"test workbook").unwrap();
        let source = root.join("source.png");
        let original = b"not-a-real-png-but-valid-storage-test";
        fs::write(&source, original).unwrap();

        let imported = import(
            data_file.to_str().unwrap(),
            "screw-1",
            source.to_str().unwrap(),
        )
        .unwrap();
        assert_eq!(counts(data_file.to_str().unwrap()).unwrap()["screw-1"], 1);
        assert_eq!(
            list(data_file.to_str().unwrap(), "screw-1").unwrap().len(),
            1
        );
        // 物理文件名遵循「螺丝ID_螺丝名_原始文件名」规则（测试数据查不到螺丝名时回退为 ID）
        assert!(imported
            .relative_path
            .contains("screw-1_screw-1_source.png"));

        let content = read_content(data_file.to_str().unwrap(), &imported.id).unwrap();
        let encoded = content.get("data").and_then(Value::as_str).unwrap();
        assert_eq!(
            base64::engine::general_purpose::STANDARD
                .decode(encoded)
                .unwrap(),
            original
        );

        let annotations = vec![json!({
            "id": "annotation-1",
            "page": 1,
            "tool": "rectangle",
            "color": "#ef4444",
            "strokeWidth": 4,
            "x": 0.1,
            "y": 0.2,
            "endX": 0.4,
            "endY": 0.5
        })];
        let updated = update(
            data_file.to_str().unwrap(),
            &imported.id,
            Some("已标注图纸".to_string()),
            Some(annotations),
            None,
        )
        .unwrap();
        assert_eq!(updated.display_name, "已标注图纸");
        assert_eq!(updated.annotations.len(), 1);
        // 设置名称变化后物理文件同步重命名，索引指向新文件名
        assert!(updated.relative_path.contains("已标注图纸"));
        assert!(!updated.relative_path.contains("source.png"));
        assert!(root
            .join("attachments")
            .join("screw-1")
            .join(&updated.relative_path.split('/').next_back().unwrap())
            .is_file());

        assert!(delete(data_file.to_str().unwrap(), &imported.id).unwrap());
        assert!(list(data_file.to_str().unwrap(), "screw-1")
            .unwrap()
            .is_empty());
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn deleting_screw_removes_only_its_attachments() {
        let (data_file, root) = test_paths("cleanup");
        fs::write(&data_file, b"test workbook").unwrap();
        let source = root.join("source.pdf");
        fs::write(&source, b"%PDF-1.4 test").unwrap();

        import(
            data_file.to_str().unwrap(),
            "screw-a",
            source.to_str().unwrap(),
        )
        .unwrap();
        import(
            data_file.to_str().unwrap(),
            "screw-b",
            source.to_str().unwrap(),
        )
        .unwrap();
        delete_for_screw(data_file.to_str().unwrap(), "screw-a").unwrap();

        assert!(list(data_file.to_str().unwrap(), "screw-a")
            .unwrap()
            .is_empty());
        assert_eq!(
            list(data_file.to_str().unwrap(), "screw-b").unwrap().len(),
            1
        );
        fs::remove_dir_all(root).unwrap();
    }
}

#[cfg(test)]
mod merge_tests {
    use super::*;
    use serde_json::json;

    pub(super) fn setup(tag: &str) -> (String, PathBuf) {
        let root = std::env::temp_dir().join(format!("mold-att-merge-{}-{}", tag, uuid::Uuid::new_v4()));
        fs::create_dir_all(&root).unwrap();
        let db = root.join("data.db");
        fs::write(&db, b"db").unwrap();
        (db.to_string_lossy().to_string(), root.join("attachments"))
    }

    pub(super) fn att(id: &str, name: &str, updated: &str) -> ScrewAttachment {
        ScrewAttachment {
            id: id.into(),
            screw_spec_id: "LS0001".into(),
            display_name: name.into(),
            file_name: format!("{}.png", id),
            mime_type: "image/png".into(),
            size: 10,
            relative_path: format!("LS0001/{}", id),
            annotations: vec![],
            sort_order: 0,
            created_at: "2026-08-01 00:00:00".into(),
            updated_at: updated.into(),
        }
    }

    pub(super) fn cloud_row(id: &str, name: &str, updated: &str) -> Value {
        json!({
            "id": id, "screwSpecId": "LS0001", "displayName": name,
            "fileName": format!("{}.png", id), "mimeType": "image/png", "size": 10,
            "relativePath": format!("LS0001/{}", id), "annotations": [], "sortOrder": 0,
            "createdAt": "2026-08-01T00:00:00+08:00", "updated_at": updated,
        })
    }

    pub(super) fn write_local(db: &str, items: &[ScrewAttachment], root: &Path) {
        let _ = db;
        fs::create_dir_all(root).unwrap();
        for item in items {
            let dir = root.join(&item.screw_spec_id);
            fs::create_dir_all(&dir).unwrap();
            fs::write(root.join(&item.relative_path), b"bytes").unwrap();
        }
        fs::write(root.join("index.json"), serde_json::to_string(items).unwrap()).unwrap();
    }

    pub(super) fn read_index(root: &Path) -> Vec<ScrewAttachment> {
        serde_json::from_str(&fs::read_to_string(root.join("index.json")).unwrap()).unwrap()
    }

    #[test]
    fn cloud_new_row_is_added_and_rename_propagates_by_newer_updated_at() {
        let (db, root) = setup("add");
        write_local(&db, &[att("a1", "旧名", "2026-08-20 10:00:00")], &root);
        let metas = vec![
            cloud_row("a1", "新名", "2026-08-21T09:00:00+08:00"),
            cloud_row("b2", "PWA新附件", "2026-08-21T10:00:00+08:00"),
        ];
        let (added, updated, removed) = merge_cloud_meta(&db, &metas).unwrap();
        assert_eq!((added, updated, removed), (1, 1, 0));
        let index = read_index(&root);
        assert_eq!(index.iter().find(|i| i.id == "a1").unwrap().display_name, "新名");
        assert!(index.iter().any(|i| i.id == "b2"));
    }

    #[test]
    fn older_cloud_row_does_not_overwrite_newer_local() {
        let (db, root) = setup("older");
        write_local(&db, &[att("a1", "本地新名", "2026-08-22 10:00:00")], &root);
        let metas = vec![cloud_row("a1", "云端旧名", "2026-08-21T09:00:00+08:00")];
        let (added, updated, removed) = merge_cloud_meta(&db, &metas).unwrap();
        assert_eq!((added, updated, removed), (0, 0, 0));
        assert_eq!(read_index(&root)[0].display_name, "本地新名");
    }

    #[test]
    fn cloud_delete_propagates_but_local_only_row_survives() {
        let (db, root) = setup("delete");
        write_local(
            &db,
            &[att("seen1", "曾在云端", "2026-08-20 10:00:00"), att("local1", "本地新建未推送", "2026-08-20 10:00:00")],
            &root,
        );
        merge_cloud_meta(&db, &[cloud_row("seen1", "曾在云端", "2026-08-20T10:00:00+08:00")]).unwrap();
        let (added, updated, removed) = merge_cloud_meta(&db, &[]).unwrap();
        assert_eq!((added, updated, removed), (0, 0, 1));
        let index = read_index(&root);
        assert!(index.iter().all(|i| i.id != "seen1"));
        assert!(index.iter().any(|i| i.id == "local1"));
        assert!(!root.join("LS0001/seen1").exists());
        assert!(root.join("LS0001/local1").exists());
    }
}

#[cfg(test)]
mod ghost_tests {
    use super::merge_cloud_meta;
    use super::merge_tests::{att, cloud_row, read_index, setup, write_local};

    /// att- 前缀（云端出身）的本地行，云端消失 → 删除传播（覆盖 seen 机制建立前的幽灵行）
    #[test]
    fn att_prefix_ghost_is_removed_even_without_seen_history() {
        let (db, root) = setup("ghost-att");
        // att- 出身 + 文件在盘 + 从未进过 seen（无 seen 文件）
        write_local(&db, &[att("att-1787050509907-x", "被删图", "2026-08-20 10:00:00")], &root);
        let (added, updated, removed) = merge_cloud_meta(&db, &[]).unwrap();
        assert_eq!((added, updated, removed), (0, 0, 1));
        assert!(read_index(&root).is_empty());
        assert!(!root.join("LS0001/att-1787050509907-x").exists());
    }

    /// PC 出身（UUID id）的本地行，云端没有且从未见过 → 保留（可能是未推送的新建附件）
    #[test]
    fn pc_origin_row_without_seen_history_survives() {
        let (db, root) = setup("ghost-uuid");
        let mut item = att("23a6778b-e450-4c11-b62e", "本地截图", "2026-08-20 10:00:00");
        item.relative_path = "LS0001/23a6778b.png".into();
        write_local(&db, &[item], &root);
        // 云端有一个别的行，避免走"云端为空"的特例路径
        let metas = vec![cloud_row("att-1", "别的", "2026-08-20T10:00:00+08:00")];
        let (added, _updated, removed) = merge_cloud_meta(&db, &metas).unwrap();
        assert_eq!((added, removed), (1, 0));
        assert!(read_index(&root).iter().any(|i| i.id == "23a6778b-e450-4c11-b62e"));
        assert!(root.join("LS0001/23a6778b.png").exists());
    }
}
