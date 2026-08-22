//! AI 变更执行器：changes 规范化、白名单校验与落库（含螺丝规格级联）。
use serde_json::{json, Value};
use std::collections::HashMap;
use tauri::State;

use crate::app_config::{self, AppState};
use crate::{attachments, backup_mgr, db, excel};

pub(crate) fn agent_writable_columns(sheet_name: &str) -> Result<Vec<&'static str>, String> {
    if sheet_name.ends_with("库存汇总") {
        return Err("库存汇总为系统计算结果，不能直接修改".to_string());
    }
    excel::SHEETS
        .iter()
        .find(|(name, _)| *name == sheet_name)
        .map(|(_, columns)| {
            columns
                .iter()
                .map(|(_, key)| *key)
                .filter(|key| *key != "id")
                .collect()
        })
        .ok_or_else(|| format!("未知业务表「{}」", sheet_name))
}


pub(crate) fn normalize_agent_change(file_path: &str, change: &Value) -> Result<Value, String> {
    let mut operation = change
        .get("operation")
        .and_then(Value::as_str)
        .ok_or_else(|| "AI 变更缺少 operation".to_string())?
        .to_string();
    if !matches!(
        operation.as_str(),
        "add" | "update" | "delete" | "set_setting" | "import" | "add_knowledge"
            | "remove_knowledge"
    ) {
        return Err(
            "AI 变更 operation 只能是 add、update、delete、set_setting、import、add_knowledge 或 remove_knowledge"
                .to_string(),
        );
    }
    let fields = change
        .get("fields")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    if operation == "add_knowledge" {
        // 知识库条目：fields.entry 为要沉淀的业务规则/口径文本。
        let entry = fields
            .get("entry")
            .and_then(Value::as_str)
            .map(str::trim)
            .unwrap_or_default();
        if entry.is_empty() {
            return Err("知识库条目 entry 不能为空".to_string());
        }
        return Ok(json!({
            "operation": "add_knowledge",
            "table": "agent_knowledge",
            "id": "",
            "fields": { "entry": entry },
            "before": null,
            "after": null,
        }));
    }
    if operation == "remove_knowledge" {
        // 删除知识库条目：fields.entry 为要删除的条目原文（精确匹配）。
        let entry = fields
            .get("entry")
            .and_then(Value::as_str)
            .map(str::trim)
            .unwrap_or_default();
        if entry.is_empty() {
            return Err("知识库删除条目 entry 不能为空".to_string());
        }
        return Ok(json!({
            "operation": "remove_knowledge",
            "table": "agent_knowledge",
            "id": "",
            "fields": { "entry": entry },
            "before": null,
            "after": null,
        }));
    }
    if operation == "set_setting" {
        if fields.is_empty() {
            return Err("AI 系统设置变更缺少字段".to_string());
        }
        if let Some(theme) = fields.get("theme") {
            match theme {
                Value::String(value) if matches!(value.as_str(), "light" | "dark" | "system") => {}
                _ => return Err("主题设置值只能是 light、dark 或 system".to_string()),
            }
        }
        return Ok(json!({
            "operation": "set_setting",
            "table": "system_settings",
            "id": "",
            "fields": fields,
            "before": null,
            "after": fields,
        }));
    }
    if operation == "import" {
        let file_path_value = fields
            .get("file_path")
            .and_then(Value::as_str)
            .unwrap_or_default();
        if file_path_value.trim().is_empty() {
            return Err("导入操作必须提供 file_path".to_string());
        }
        let table = change
            .get("table")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string();
        return Ok(json!({
            "operation": "import",
            "table": table,
            "id": "",
            "fields": fields,
            "before": null,
            "after": null,
        }));
    }
    let table = change
        .get("table")
        .and_then(Value::as_str)
        .ok_or_else(|| "AI 变更缺少 table".to_string())?;
    let allowed_columns = agent_writable_columns(table)?;
    let id = change
        .get("id")
        .and_then(Value::as_str)
        .unwrap_or_default()
        .trim()
        .to_string();
    if operation != "delete" && fields.is_empty() {
        return Err("AI 变更没有可写字段".to_string());
    }
    for key in fields.keys() {
        if !allowed_columns.contains(&key.as_str()) {
            return Err(format!("表「{}」不允许修改字段「{}」", table, key));
        }
    }
    if operation != "add" && id.is_empty() {
        return Err("更新或删除操作必须提供记录 id".to_string());
    }
    // 防御：AI 误用 add 创建与现有记录同 id 的新记录时，自动转为 update（合并字段），避免产生重复记录。
    if operation == "add" && !id.is_empty() && excel::get_by_id(file_path, table, &id)?.is_some() {
        operation = "update".to_string();
    }
    let before = if operation == "add" {
        Value::Null
    } else {
        excel::get_by_id(file_path, table, &id)?
            .map(|row| serde_json::to_value(row).unwrap_or(Value::Null))
            .ok_or_else(|| format!("表「{}」中未找到记录「{}」", table, id))?
    };
    let after = if operation == "delete" {
        Value::Null
    } else if operation == "add" {
        Value::Object(fields.clone())
    } else {
        let mut candidate = before.as_object().cloned().unwrap_or_default();
        for (key, value) in &fields {
            candidate.insert(key.clone(), value.clone());
        }
        Value::Object(candidate)
    };
    Ok(json!({
        "operation": operation,
        "table": table,
        "id": id,
        "fields": fields,
        "before": before,
        "after": after,
    }))
}


/// 应用 AI 提出的系统设置变更（set_setting）。
/// 支持白名单配置项：backup_count、allow_delete、backup_path；theme 由界面端执行，不在此处处理。
pub(crate) fn apply_agent_setting(
    state: &State<AppState>,
    fields: &serde_json::Map<String, Value>,
) -> Result<Value, String> {
    let mut next = state.config.lock().map_err(|e| e.to_string())?.clone();
    let mut applied: Vec<String> = Vec::new();
    for (key, value) in fields {
        match key.as_str() {
            "backup_count" => {
                if let Some(count) = value.as_u64() {
                    next.backup_count = count.max(1).min(100) as usize;
                    applied.push(format!("备份保留数量={}", next.backup_count));
                }
            }
            "allow_delete" => {
                if let Some(flag) = value.as_bool() {
                    next.allow_delete = flag;
                    applied.push(format!(
                        "允许删除数据={}",
                        if flag { "开启" } else { "关闭" }
                    ));
                }
            }
            "backup_path" => {
                if let Value::String(path) = value {
                    let path = path.trim().to_string();
                    if !path.is_empty() {
                        next.backup_path = Some(path.clone());
                        applied.push(format!("备份目录={}", path));
                    }
                }
            }
            _ => {}
        }
    }
    if applied.is_empty() {
        return Err("没有可应用的系统设置项（支持的配置：backup_count、allow_delete、backup_path；主题由界面直接执行）".to_string());
    }
    app_config::persist_config(&state, next)?;
    Ok(
        json!({ "success": true, "operation": "set_setting", "table": "system_settings", "result": applied }),
    )
}


/// 执行单条已归一化的 AI 变更（不负责备份与清理，由调用方统一处理）。
/// 拆分名称列表（逗号/顿号/分号/竖线分隔）。
pub(crate) fn split_tool_names(raw: &str) -> Vec<String> {
    raw.split(|c| matches!(c, ',' | '，' | '、' | ';' | '；' | '|'))
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .collect()
}


/// 按名称查找冲头/牙板（业务唯一键归一匹配），不存在则自动创建（云端+本地）。
/// 返回 (冲头/牙板 id, 是否新建)。
pub(crate) fn find_or_create_tool(
    file_path: &str,
    sheet_name: &str,
    name: &str,
) -> Result<(String, bool), String> {
    let conn = db::connect(file_path)?;
    let rows = db::get_all(&conn, sheet_name)?;
    drop(conn);
    // 用业务唯一键匹配（冲头简写/全写、牙板机型线径归一）。
    let candidate = std::collections::HashMap::from([("name".to_string(), name.to_string())]);
    let candidate_key = excel::business_unique_key(sheet_name, &candidate);
    for row in &rows {
        let key = excel::business_unique_key(sheet_name, row);
        if key == candidate_key {
            let id = row.get("id").cloned().unwrap_or_default();
            if !id.is_empty() {
                return Ok((id, false));
            }
        }
    }
    // 不存在 → 创建（名称列只填 name，其余留空由用户后续补充）
    let mut new_row = HashMap::new();
    new_row.insert("name".to_string(), name.to_string());
    let created = excel::add_row(file_path, sheet_name, &new_row)?;
    let id = created.get("id").cloned().unwrap_or_default();
    Ok((id, true))
}


/// AI 新增螺丝规格：级联创建/查找冲头与牙板，写主表，并建立关联表。
pub(crate) fn agent_add_screw_spec(
    file_path: &str,
    fields: &HashMap<String, String>,
) -> Result<HashMap<String, String>, String> {
    let punch_names = fields
        .get("punch")
        .map(|s| split_tool_names(s))
        .unwrap_or_default();
    let die_names = fields
        .get("die")
        .map(|s| split_tool_names(s))
        .unwrap_or_default();

    let mut created = Vec::new();
    let mut punch_ids = Vec::new();
    for name in &punch_names {
        let (id, is_new) = find_or_create_tool(file_path, "冲头信息表", name)?;
        punch_ids.push(id);
        if is_new {
            created.push(format!("冲头「{}」", name));
        }
    }
    let mut die_ids = Vec::new();
    for name in &die_names {
        let (id, is_new) = find_or_create_tool(file_path, "牙板信息表", name)?;
        die_ids.push(id);
        if is_new {
            created.push(format!("牙板「{}」", name));
        }
    }

    // 写螺丝主表：punch/die 只存「外显的第一个」名称（业务约定：主表不存多值，
    // 全部关联放关联表，外显标记走关联表 isPrimary 字段）。
    let mut screw = fields.clone();
    if punch_names.is_empty() {
        screw.remove("punch");
    } else {
        screw.insert("punch".to_string(), punch_names[0].clone());
    }
    if die_names.is_empty() {
        screw.remove("die");
    } else {
        screw.insert("die".to_string(), die_names[0].clone());
    }
    let mut result = excel::add_row(file_path, "螺丝规格表", &screw)?;
    let screw_id = result.get("id").cloned().unwrap_or_default();

    // 建立关联（云端 + 本地，复用 add_row 的双写）。第一个关联标记为「外显」(isPrimary=true)。
    let mut punch_rel = Vec::new();
    for (i, pid) in punch_ids.iter().enumerate() {
        let mut rel = HashMap::new();
        rel.insert("punchId".to_string(), pid.clone());
        rel.insert("screwSpecId".to_string(), screw_id.clone());
        rel.insert("isPrimary".to_string(), if i == 0 { "true" } else { "false" }.to_string());
        punch_rel.push(rel);
    }
    for rel in punch_rel {
        let _ = excel::add_row(file_path, "冲头-螺丝规格关联", &rel);
    }
    let mut die_rel = Vec::new();
    for (i, did) in die_ids.iter().enumerate() {
        let mut rel = HashMap::new();
        rel.insert("dieId".to_string(), did.clone());
        rel.insert("screwSpecId".to_string(), screw_id.clone());
        rel.insert("isPrimary".to_string(), if i == 0 { "true" } else { "false" }.to_string());
        die_rel.push(rel);
    }
    for rel in die_rel {
        let _ = excel::add_row(file_path, "牙板-螺丝规格关联", &rel);
    }

    if !created.is_empty() {
        result.insert(
            "agentExtra".to_string(),
            format!("自动创建：{}", created.join("、")),
        );
    }
    Ok(result)
}


/// AI 更新螺丝规格：若 punch/die 名称变化，级联创建/查找工具并重建关联。
pub(crate) fn agent_update_screw_spec(
    file_path: &str,
    id: &str,
    fields: &HashMap<String, String>,
) -> Result<HashMap<String, String>, String> {
    let punch_names = fields
        .get("punch")
        .map(|s| split_tool_names(s))
        .unwrap_or_default();
    let die_names = fields
        .get("die")
        .map(|s| split_tool_names(s))
        .unwrap_or_default();

    let mut created = Vec::new();
    let mut punch_ids = Vec::new();
    for name in &punch_names {
        let (pid, is_new) = find_or_create_tool(file_path, "冲头信息表", name)?;
        punch_ids.push(pid);
        if is_new {
            created.push(format!("冲头「{}」", name));
        }
    }
    let mut die_ids = Vec::new();
    for name in &die_names {
        let (did, is_new) = find_or_create_tool(file_path, "牙板信息表", name)?;
        die_ids.push(did);
        if is_new {
            created.push(format!("牙板「{}」", name));
        }
    }

    // 更新主表字段（punch/die 只存「外显的第一个」名称，业务约定同 agent_add_screw_spec）。
    let mut screw = fields.clone();
    if punch_names.is_empty() {
        screw.remove("punch");
    } else {
        screw.insert("punch".to_string(), punch_names[0].clone());
    }
    if die_names.is_empty() {
        screw.remove("die");
    } else {
        screw.insert("die".to_string(), die_names[0].clone());
    }
    let mut result = excel::update_row(file_path, "螺丝规格表", id, &screw)?;

    // 重建关联：先删旧关联，再建新关联。
    let conn = db::connect(file_path)?;
    let _ = db::delete_where(&conn, "冲头-螺丝规格关联", "screwSpecId", id);
    let _ = db::delete_where(&conn, "牙板-螺丝规格关联", "screwSpecId", id);
    drop(conn);
    for (i, pid) in punch_ids.iter().enumerate() {
        let mut rel = HashMap::new();
        rel.insert("punchId".to_string(), pid.clone());
        rel.insert("screwSpecId".to_string(), id.to_string());
        rel.insert("isPrimary".to_string(), if i == 0 { "true" } else { "false" }.to_string());
        let _ = excel::add_row(file_path, "冲头-螺丝规格关联", &rel);
    }
    for (i, did) in die_ids.iter().enumerate() {
        let mut rel = HashMap::new();
        rel.insert("dieId".to_string(), did.clone());
        rel.insert("screwSpecId".to_string(), id.to_string());
        rel.insert("isPrimary".to_string(), if i == 0 { "true" } else { "false" }.to_string());
        let _ = excel::add_row(file_path, "牙板-螺丝规格关联", &rel);
    }

    if !created.is_empty() {
        result.insert(
            "agentExtra".to_string(),
            format!("自动创建：{}", created.join("、")),
        );
    }
    Ok(result)
}


pub(crate) fn apply_one_normalized_change(
    state: &State<AppState>,
    file_path: &str,
    normalized: &Value,
) -> Result<Value, String> {
    let operation = normalized
        .get("operation")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let table = normalized
        .get("table")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let id = normalized
        .get("id")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let fields = normalized
        .get("fields")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    let config = state.config.lock().map_err(|e| e.to_string())?.clone();
    if operation == "delete" && !config.allow_delete {
        return Err("系统当前未启用删除权限，请先在配置管理中开启".to_string());
    }
    if operation == "set_setting" {
        return apply_agent_setting(state, &fields);
    }
    if operation == "add_knowledge" {
        // 知识库条目：写入本地 config（去重、上限 100 条）+ 异步推云端（PC/移动端共用）。
        let entry = fields
            .get("entry")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string();
        let mut next = state.config.lock().map_err(|e| e.to_string())?.clone();
        if next.agent_knowledge.contains(&entry) {
            return Err("该条目已存在，无需重复添加".to_string());
        }
        next.agent_knowledge.push(entry.clone());
        if next.agent_knowledge.len() > 100 {
            next.agent_knowledge = next.agent_knowledge.split_off(next.agent_knowledge.len() - 100);
        }
        let count = next.agent_knowledge.len();
        app_config::persist_config(state, next)?;
        let client = state.supabase_client.clone();
        tauri::async_runtime::spawn_blocking(move || {
            let _ = client.push_agent_knowledge(&entry);
        });
        return Ok(json!({
            "success": true,
            "operation": "add_knowledge",
            "table": "agent_knowledge",
            "result": { "count": count },
        }));
    }
    if operation == "remove_knowledge" {
        // 删除知识库条目：fields.entry 精确匹配已有条目，未命中则报错；删除后同步云端。
        let entry = fields
            .get("entry")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string();
        let mut next = state.config.lock().map_err(|e| e.to_string())?.clone();
        let index = next
            .agent_knowledge
            .iter()
            .position(|item| item == &entry)
            .ok_or_else(|| {
                format!(
                    "知识库中未找到与「{}」完全一致的条目，无法删除",
                    entry
                )
            })?;
        let removed = next.agent_knowledge.remove(index);
        let count = next.agent_knowledge.len();
        app_config::persist_config(state, next)?;
        let client = state.supabase_client.clone();
        let entry = removed.clone();
        tauri::async_runtime::spawn_blocking(move || {
            let _ = client.delete_agent_knowledge(&entry);
        });
        return Ok(json!({
            "success": true,
            "operation": "remove_knowledge",
            "table": "agent_knowledge",
            "result": { "removed": removed, "count": count },
        }));
    }
    if operation == "import" {
        return Err("AI 自动导入暂不支持，请确认后在界面手动导入该文件".to_string());
    }
    let map: std::collections::HashMap<String, String> = fields
        .into_iter()
        .map(|(key, value)| {
            let text = match value {
                Value::String(value) => value,
                Value::Number(value) => value.to_string(),
                Value::Bool(value) => value.to_string(),
                Value::Null => String::new(),
                other => other.to_string(),
            };
            (key, text)
        })
        .collect();
    let result = match operation {
        "add" if table == "螺丝规格表" => serde_json::to_value(
            agent_add_screw_spec(file_path, &map)?,
        )
        .unwrap_or(json!({})),
        "add" => serde_json::to_value(excel::add_row(file_path, table, &map)?).unwrap_or(json!({})),
        "update" if table == "螺丝规格表" => serde_json::to_value(
            agent_update_screw_spec(file_path, id, &map)?,
        )
        .unwrap_or(json!({})),
        "update" => serde_json::to_value(excel::update_row(file_path, table, id, &map)?)
            .unwrap_or(json!({})),
        "delete" => {
            let deleted = excel::delete_row(file_path, table, id)?;
            if deleted && table == "螺丝规格表" {
                attachments::delete_for_screw(file_path, id)?;
            }
            json!({ "deleted": deleted, "id": id })
        }
        _ => return Err("未知 AI 变更操作".to_string()),
    };
    Ok(json!({ "success": true, "operation": operation, "table": table, "result": result }))
}


#[tauri::command]
pub(crate) fn apply_agent_change(state: State<AppState>, change: Value) -> Result<Value, String> {
    let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    let normalized = normalize_agent_change(&file_path, &change)?;
    let config = state.config.lock().map_err(|e| e.to_string())?.clone();
    let backup_dir = backup_mgr::get_backup_dir_for_file(&file_path, &config);
    backup_mgr::do_backup(&file_path, &backup_dir, "AI 变更前备份")?;
    let result = apply_one_normalized_change(&state, &file_path, &normalized)?;
    backup_mgr::cleanup_old_backups(&backup_dir, config.backup_count)?;
    Ok(result)
}


/// 过滤 AI 批量变更中与「螺丝规格级联创建」重复的工具 add。
///
/// 规则：若同批变更中已存在螺丝规格（screw_spec）的 add/update（其 fields 里的
/// punch/die 会被 agent_add_screw_spec / agent_update_screw_spec 级联创建并关联），
/// 则跳过对同批中同名的「冲头-规格」/「牙板-规格」独立 add，避免重复创建。
pub(crate) fn dedupe_agent_changes(changes: &[Value]) -> Vec<Value> {
    // 第一遍：收集螺丝规格关联的工具名（作为级联已处理的名字集合）。
    let mut linked_names: Vec<String> = Vec::new();
    for c in changes {
        let table = c
            .get("table")
            .and_then(Value::as_str)
            .unwrap_or_default();
        let operation = c
            .get("operation")
            .and_then(Value::as_str)
            .unwrap_or_default();
        if table != "screw_spec" || !matches!(operation, "add" | "update") {
            continue;
        }
        let fields = c.get("fields").and_then(Value::as_object);
        if let Some(fields) = fields {
            for key in ["punch", "die"] {
                if let Some(v) = fields.get(key).and_then(Value::as_str) {
                    for name in split_tool_names(v) {
                        if !linked_names.contains(&name) {
                            linked_names.push(name);
                        }
                    }
                }
            }
        }
    }
    if linked_names.is_empty() {
        return changes.to_vec();
    }
    // 第二遍：过滤掉被级联覆盖的「冲头-规格」/「牙板-规格」add。
    changes
        .iter()
        .filter(|c| {
            let table = c
                .get("table")
                .and_then(Value::as_str)
                .unwrap_or_default();
            let operation = c
                .get("operation")
                .and_then(Value::as_str)
                .unwrap_or_default();
            if !matches!(table, "punch" | "die") || operation != "add" {
                return true;
            }
            let name = c
                .get("fields")
                .and_then(Value::as_object)
                .and_then(|f| f.get("name"))
                .and_then(Value::as_str)
                .unwrap_or_default();
            !linked_names.iter().any(|n| n == name)
        })
        .cloned()
        .collect()
}


/// 批量应用 AI 提出的多条变更：一次「变更前备份」+ 逐条执行 + 一次清理。
/// 避免逐条调用 apply_agent_change 时每条都备份（大数量级变更会产生大量备份并刷掉旧备份）。
#[tauri::command]
pub(crate) fn apply_agent_changes(state: State<AppState>, changes: Vec<Value>) -> Result<Value, String> {
    let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    let config = state.config.lock().map_err(|e| e.to_string())?.clone();
    if changes.is_empty() {
        return Ok(json!({ "success": true, "applied": [], "failed": [] }));
    }
    let backup_dir = backup_mgr::get_backup_dir_for_file(&file_path, &config);
    backup_mgr::do_backup(&file_path, &backup_dir, "AI 批量变更前备份")?;
    // 去重：螺丝规格 add 已通过级联创建/关联冲头牙板，过滤掉同批同名
    // 冲头/牙板 add，避免重复创建导致「AI 声称成功但数据不一致」。
    let filtered_changes = dedupe_agent_changes(&changes);
    let mut applied: Vec<Value> = Vec::new();
    let mut failed: Vec<Value> = Vec::new();
    for (index, change) in filtered_changes.iter().enumerate() {
        let outcome = normalize_agent_change(&file_path, change)
            .and_then(|normalized| apply_one_normalized_change(&state, &file_path, &normalized));
        match outcome {
            Ok(result) => {
                // changeIndex 让前端能精确把成功结果对应回原始变更，避免失败项导致摘要错位。
                let mut entry = result;
                if let Some(map) = entry.as_object_mut() {
                    map.insert("changeIndex".to_string(), json!(index));
                }
                applied.push(entry);
            }
            Err(error) => failed.push(json!({ "change": change, "error": error })),
        }
    }
    backup_mgr::cleanup_old_backups(&backup_dir, config.backup_count)?;
    Ok(json!({ "success": true, "applied": applied, "failed": failed }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn agent_add_screw_spec_creates_missing_punch_and_links() {
        // 新建临时数据库
        let root =
            std::env::temp_dir().join(format!("mold-agent-screw-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&root).unwrap();
        let db_path = root.join("mold-data.db").to_string_lossy().to_string();
        let conn = db::connect(&db_path).unwrap();
        db::init_schema(&conn).unwrap();
        drop(conn);

        let mut fields = HashMap::new();
        fields.insert("name".to_string(), "M3x8 螺丝".to_string());
        fields.insert("punch".to_string(), "JMP M20".to_string());
        fields.insert("die".to_string(), "M3-24".to_string());

        let result = agent_add_screw_spec(&db_path, &fields).unwrap();
        assert!(!result.get("id").unwrap_or(&String::new()).is_empty());

        // 冲头应被自动创建
        let conn = db::connect(&db_path).unwrap();
        let punches = db::get_all(&conn, "冲头信息表").unwrap();
        assert_eq!(punches.len(), 1);
        assert_eq!(punches[0].get("name").map(String::as_str), Some("JMP M20"));
        // 牙板应被自动创建
        let dies = db::get_all(&conn, "牙板信息表").unwrap();
        assert_eq!(dies.len(), 1);
        assert_eq!(dies[0].get("name").map(String::as_str), Some("M3-24"));
        // 关联应建立
        let punch_rels = db::get_all(&conn, "冲头-螺丝规格关联").unwrap();
        assert_eq!(punch_rels.len(), 1);
        assert_eq!(punch_rels[0].get("screwSpecId"), result.get("id"));
        let die_rels = db::get_all(&conn, "牙板-螺丝规格关联").unwrap();
        assert_eq!(die_rels.len(), 1);
        drop(conn);
        fs::remove_dir_all(root).unwrap();
    }
}
