//! AI 助手命令：对话、上下文构建、知识库/记忆/会话、Excel 对比分析。
use serde_json::{json, Value};
use std::path::Path;
use tauri::{Emitter, State};

use crate::agent;
use crate::app_config::{
    self, AgentConfig, AgentProfile, AppState, agent_preset, zen_endpoint, zen_model,
    zen_models_json, AGENT_FORMAT_CC, AGENT_PROTOCOL_ANTHROPIC, AGENT_PROTOCOL_OPENAI,
    AGENT_PROVIDER_OPENCODE_ZEN, AGENT_PROVIDER_OPENCODE_ZEN_FREE, OPENCODE_ZEN_ENDPOINT,
};
use crate::agent_exec;
use crate::{attachments, excel, secret_store};

pub(crate) fn build_agent_context(
    file_path: &str,
    memory: &[String],
    knowledge: &[String],
) -> Result<String, String> {
    let schema: Vec<Value> = excel::SHEETS
        .iter()
        .map(|(name, columns)| json!({
            "table": name,
            "readOnly": name.ends_with("库存汇总"),
            "columns": columns.iter().map(|(label, key)| json!({ "key": key, "label": label })).collect::<Vec<_>>()
        }))
        .collect();
    // 一次性读取全部表（本地 SQLite，毫秒级），避免重复建连。
    let mut rows_by_sheet: Vec<(&'static str, Vec<std::collections::HashMap<String, String>>)> =
        Vec::with_capacity(excel::SHEETS.len());
    for (sheet_name, _) in excel::SHEETS {
        let rows = excel::get_all(file_path, sheet_name)?;
        rows_by_sheet.push((sheet_name, rows));
    }
    let is_summary = |name: &str| name.ends_with("库存汇总");
    let is_record = |name: &str| name.ends_with("记录") || name.ends_with("关联");
    // 汇总表排在最前：库存查询的核心数据，且行数 = 物料数，业务上有限，尽量全量给 AI。
    let mut order: Vec<usize> = (0..rows_by_sheet.len()).collect();
    order.sort_by_key(|&i| !is_summary(rows_by_sheet[i].0));

    let mut remaining = 500usize;
    let mut data = serde_json::Map::new();
    let mut totals = serde_json::Map::new();
    for index in order {
        if remaining == 0 {
            break;
        }
        let (sheet_name, rows) = &rows_by_sheet[index];
        let total = rows.len();
        totals.insert((*sheet_name).to_string(), json!(total));
        // 汇总表全量；记录/关联表最多 40 条；信息表最多 120 条；均取最新（倒序）。
        let max_rows = if is_summary(sheet_name) {
            total
        } else if is_record(sheet_name) {
            40.min(total)
        } else {
            120.min(total)
        };
        let take = max_rows.min(remaining);
        remaining = remaining.saturating_sub(take);
        let selected: Vec<_> = rows.iter().rev().take(take).cloned().collect();
        data.insert(
            (*sheet_name).to_string(),
            serde_json::to_value(selected).unwrap_or(json!([])),
        );
    }
    // 新品配模推荐证据图：完整保留历史螺丝 → 已验证冲头/牙板关联，并附带库存。
    // 这部分不受上面的 500 行通用上下文预算限制，避免关联表被截断后 AI 误判“无可推荐”。
    let sheet_rows = |name: &str| {
        rows_by_sheet
            .iter()
            .find(|(sheet, _)| *sheet == name)
            .map(|(_, rows)| rows.as_slice())
            .unwrap_or(&[])
    };
    let screws = sheet_rows("螺丝规格表");
    let punches = sheet_rows("冲头信息表");
    let dies = sheet_rows("牙板信息表");
    let punch_links = sheet_rows("冲头-螺丝规格关联");
    let die_links = sheet_rows("牙板-螺丝规格关联");
    let punch_stock = sheet_rows("冲头库存汇总");
    let die_stock = sheet_rows("牙板库存汇总");
    let main_molds = sheet_rows("主模具信息表");
    let main_mold_links = sheet_rows("主模具-线材关联");
    let main_mold_stock = sheet_rows("主模具库存汇总");

    let mut tooling_history: Vec<Value> = Vec::with_capacity(screws.len());
    for screw in screws {
        let screw_id = screw.get("id").map(String::as_str).unwrap_or("");
        let linked_punches: Vec<Value> = punch_links
            .iter()
            .filter(|link| link.get("screwSpecId").map(String::as_str) == Some(screw_id))
            .filter_map(|link| {
                let punch_id = link.get("punchId")?.as_str();
                let tool = punches
                    .iter()
                    .find(|row| row.get("id").map(String::as_str) == Some(punch_id))?;
                let stock = punch_stock
                    .iter()
                    .find(|row| row.get("punchId").map(String::as_str) == Some(punch_id));
                Some(json!({
                    "tool": tool,
                    "stock": stock,
                    "evidence": "verified_link"
                }))
            })
            .collect();
        let linked_dies: Vec<Value> = die_links
            .iter()
            .filter(|link| link.get("screwSpecId").map(String::as_str) == Some(screw_id))
            .filter_map(|link| {
                let die_id = link.get("dieId")?.as_str();
                let tool = dies
                    .iter()
                    .find(|row| row.get("id").map(String::as_str) == Some(die_id))?;
                let stock = die_stock
                    .iter()
                    .find(|row| row.get("dieId").map(String::as_str) == Some(die_id));
                Some(json!({
                    "tool": tool,
                    "stock": stock,
                    "evidence": "verified_link"
                }))
            })
            .collect();
        tooling_history.push(json!({
            "screw": screw,
            "verifiedPunches": linked_punches,
            "verifiedDies": linked_dies
        }));
    }

    let main_mold_candidates: Vec<Value> = main_molds
        .iter()
        .map(|tool| {
            let tool_id = tool.get("id").map(String::as_str).unwrap_or("");
            let wires: Vec<&str> = main_mold_links
                .iter()
                .filter(|link| link.get("mainMoldId").map(String::as_str) == Some(tool_id))
                .filter_map(|link| link.get("wireMaterial").map(String::as_str))
                .collect();
            let stock = main_mold_stock
                .iter()
                .find(|row| row.get("mainMoldId").map(String::as_str) == Some(tool_id));
            json!({ "tool": tool, "wireMaterials": wires, "stock": stock })
        })
        .collect();
    let tooling_recommendation = json!({
        "history": tooling_history,
        "allPunches": punches,
        "allDies": dies,
        "mainMolds": main_mold_candidates,
        "evidenceRules": {
            "verified_link": "系统中已有螺丝与该工具的关联记录，可作为强证据",
            "similar_spec": "仅由相似螺丝规格/头型/牙型推测，必须人工确认",
            "wire_compatible": "仅线材或线径相容，不能代表已验证可生产"
        }
    });

    // 附件感知：列出有附件的螺丝规格（id → 附件数），未列出 = 无附件。
    let attachment_counts = attachments::counts(file_path).unwrap_or_default();
    let mut attachments_map = serde_json::Map::new();
    for (id, count) in &attachment_counts {
        if *count > 0 {
            attachments_map.insert(id.clone(), json!(count));
        }
    }
    // 跨会话记忆：最近 8 条问答摘要。
    let recent_memory: Vec<&String> = memory.iter().rev().take(8).collect();
    // 知识库：主人确认沉淀的业务知识条目（跨会话、跨电脑生效，随 WebDAV 同步）。
    serde_json::to_string(&json!({
        "schema": schema,
        "data": data,
        "totals": totals,
        "attachments": attachments_map,
        "memory": recent_memory,
        "knowledge": knowledge,
        "toolingRecommendation": tooling_recommendation,
        "formatRules": SPEC_FORMAT_RULES
    }))
    .map_err(|e| format!("构建 AI 数据上下文失败: {}", e))
}


/// 规格/尺寸类字段的输入格式规范（与前端 SpecInput/parseSpecText 一致）。
/// AI 在修正已有数据的格式错误时，以此规则判断并生成 update 变更。
pub(crate) const SPEC_FORMAT_RULES: &str = r#"规格/尺寸类字段（列名含“规格”或“尺寸”的字段，如螺丝规格、冲头规格）遵循以下输入格式规范：
1. 数值表达式（尺寸组合/公差等，如 4.2 × 13）的乘号统一为 ×：4.2*13、4.2x13、4.2×13、4.2 × 13 都应规范为「4.2 × 13」。注意：本条只适用于纯数值表达式，不适用于编码名（见第 5 条）。
2. 范围用 ~ 分隔，两侧带空格。例如 7.7~8.1 规范为「7.7 ~ 8.1」。注意“1.9-2.0”这类后数大于前数的写法也属于范围，应规范为「1.9 ~ 2.0」。
3. 公差表示（注意：8.0-0.5、3.0±0.15 这类属于公差，不是纯数字）：
   - 对称公差用 ±：8±0.5 → 「8 ± 0.5」，3.0±0.15 → 「3 ± 0.15」
   - 仅上偏差：8+0.05 → 「8 +0.05」
   - 仅下偏差：8-0.02 → 「8 -0.02」，8.0-0.5 → 「8 -0.5」，46.0-0.1 → 「46 -0.1」
   - 非对称上下偏差：8+0.05/-0.02 → 「8 +0.05 / -0.02」
   - 无偏差：8 → 「8」
4. 公差的名义值、范围的端点、纯数字，所有数值都最多保留 3 位小数并去掉尾零：5.20 → 「5.2」，8.0 → 「8」。
5. 编码名（如牙板 M1.7-48*6、M2.6-28*11.8束、M4.2-18X16）：整体不改写，乘号符号也保持原样、不要修改（牙板等编码名业务上统一使用 *，个别历史数据可能是 X，但不要提议把它们改成 ×）。只有用户明确要求统一时，才按用户指定的符号处理。
6. 可带前缀（Φ、W=、D=、介、垫）和后缀（牙10、束、割尾），规范显示时前缀/后缀保留，如「Φ 4.2 × 13 牙10」。
当用户要求“修正格式错误/规范化数据”时，逐条检查这些字段是否符合上述规范，对不符合的记录生成 update 变更，把字段值修正为规范显示值。"#;


/// 当前启用的配置档案；无 active 匹配时回退到第一份。
pub(crate) fn active_agent_profile(config: &AgentConfig) -> Option<&AgentProfile> {
    config
        .profiles
        .iter()
        .find(|profile| profile.id == config.active)
        .or_else(|| config.profiles.first())
}


/// 配置档案的 API 协议：Zen 按模型注册表自动选择；自定义 cc 使用 Anthropic；其余内置按预设。
pub(crate) fn profile_protocol(profile: &AgentProfile) -> &'static str {
    if profile.kind == "builtin"
        && matches!(
            profile.provider.as_str(),
            AGENT_PROVIDER_OPENCODE_ZEN | AGENT_PROVIDER_OPENCODE_ZEN_FREE
        )
    {
        zen_model(&profile.model)
            .map(|preset| preset.protocol)
            .unwrap_or(AGENT_PROTOCOL_OPENAI)
    } else if profile.kind == "custom" && profile.format == AGENT_FORMAT_CC {
        AGENT_PROTOCOL_ANTHROPIC
    } else if profile.kind == "builtin" {
        agent_preset(&profile.provider)
            .map(|preset| preset.protocol)
            .unwrap_or(AGENT_PROTOCOL_OPENAI)
    } else {
        AGENT_PROTOCOL_OPENAI
    }
}


/// 配置档案的请求地址：Zen 按模型协议自动路由；自定义用用户填写的 endpoint；其他内置用预设。
pub(crate) fn profile_endpoint(profile: &AgentProfile) -> Result<String, String> {
    if profile.kind == "builtin"
        && matches!(
            profile.provider.as_str(),
            AGENT_PROVIDER_OPENCODE_ZEN | AGENT_PROVIDER_OPENCODE_ZEN_FREE
        )
    {
        return Ok(zen_endpoint(profile_protocol(profile)));
    }
    if profile.kind == "custom" {
        let endpoint = profile.endpoint.trim().trim_end_matches('/');
        if !(endpoint.starts_with("https://")
            || endpoint.starts_with("http://localhost")
            || endpoint.starts_with("http://127.0.0.1"))
        {
            return Err("API 地址必须使用 HTTPS；仅本机服务允许 HTTP".to_string());
        }
        Ok(endpoint.to_string())
    } else {
        Ok(agent_preset(&profile.provider)
            .map(|preset| preset.endpoint.to_string())
            .unwrap_or_default())
    }
}



/// 内置服务商列表（前端「添加配置-内置」下拉使用）。
/// 注意：opencode Zen（OpenAI 兼容）与 Claude Code / Anthropic Messages（cc）是两个独立服务，不要绑定。
pub(crate) fn builtin_agent_providers() -> Value {
    json!([
        {"value":"deepseek","label":"DeepSeek","model":"deepseek-v4-flash","protocol":"openai","needsApiKey":true},
        {"value":"openai","label":"OpenAI","model":"gpt-4.1-mini","protocol":"openai","needsApiKey":true},
        {"value":"glm","label":"智谱 GLM","model":"glm-4-flash-250414","protocol":"openai","needsApiKey":true},
        {"value":"anthropic","label":"Claude Code","model":"claude-sonnet-4-6","protocol":"anthropic","needsApiKey":true},
        {"value":"opencode-zen-free","label":"OpenCode Zen（免费）","model":"deepseek-v4-flash-free","protocol":"openai","needsApiKey":false},
        {"value":"opencode-zen","label":"OpenCode Zen（需 Key）","model":"deepseek-v4-flash","protocol":"openai","needsApiKey":true},
        {"value":"qwen","label":"通义千问","model":"qwen-plus","protocol":"openai","needsApiKey":true},
        {"value":"gemini","label":"Gemini","model":"gemini-3.6-flash","protocol":"gemini","needsApiKey":true}
    ])
}


#[tauri::command]
pub(crate) fn get_agent_config(state: State<AppState>) -> Result<Value, String> {
    let config = state.config.lock().map_err(|e| e.to_string())?;
    let profiles: Vec<Value> = config
        .agent
        .profiles
        .iter()
        .map(|profile| {
            let api_key_required = if profile.kind == "builtin" {
                agent_preset(&profile.provider)
                    .map(|preset| preset.needs_api_key)
                    .unwrap_or(true)
            } else {
                true
            };
            json!({
                "id": profile.id,
                "name": profile.name,
                "kind": profile.kind,
                "provider": profile.provider,
                "format": profile.format,
                "endpoint": profile.endpoint,
                "model": profile.model,
                "apiKeyConfigured": secret_store::exists(&app_config::profile_key_account(&profile.id)),
                "apiKeyRequired": api_key_required,
            })
        })
        .collect();
    Ok(json!({
        "profiles": profiles,
        "active": config.agent.active,
        "credentialStore": secret_store::platform_store_name(),
        "builtins": builtin_agent_providers(),
        "ccEndpoint": OPENCODE_ZEN_ENDPOINT,
        "ccModels": zen_models_json(false),
        "zenFreeModels": zen_models_json(true),
        "zenModels": zen_models_json(false),
    }))
}


#[tauri::command]
pub(crate) fn set_agent_config(
    state: State<AppState>,
    profiles: Vec<Value>,
    active: String,
) -> Result<Value, String> {
    let mut parsed: Vec<AgentProfile> = Vec::new();
    let mut keys: Vec<(String, String)> = Vec::new();
    for raw in &profiles {
        let id = raw
            .get("id")
            .and_then(Value::as_str)
            .map(str::to_string)
            .ok_or_else(|| "AI 配置缺少 id".to_string())?;
        let name = raw
            .get("name")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_string();
        let kind = raw
            .get("kind")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_string();
        if !matches!(kind.as_str(), "builtin" | "custom") {
            return Err("配置类型只能是内置(builtin)或自定义(custom)".to_string());
        }
        let provider = raw
            .get("provider")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_string();
        let format = raw
            .get("format")
            .and_then(Value::as_str)
            .unwrap_or(AGENT_PROTOCOL_OPENAI)
            .trim()
            .to_string();
        let mut endpoint = raw
            .get("endpoint")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_string();
        let mut model = raw
            .get("model")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_string();
        if kind == "builtin" {
            let preset =
                agent_preset(&provider).ok_or_else(|| format!("未知内置服务商「{}」", provider))?;
            endpoint = preset.endpoint.to_string();
            if model.is_empty() {
                model = preset.model.to_string();
            }
            if model.chars().count() > 120 {
                return Err("模型名称不能超过 120 个字符".to_string());
            }
            if matches!(
                provider.as_str(),
                AGENT_PROVIDER_OPENCODE_ZEN | AGENT_PROVIDER_OPENCODE_ZEN_FREE
            ) {
                let zen = zen_model(&model).ok_or_else(|| {
                    format!("未知 OpenCode Zen 模型「{}」，请从预设列表选择", model)
                })?;
                if provider == AGENT_PROVIDER_OPENCODE_ZEN_FREE && !zen.free {
                    return Err(format!("模型「{}」不在 OpenCode Zen 免费预设中", model));
                }
                endpoint = zen_endpoint(zen.protocol);
            }
        } else {
            if !matches!(format.as_str(), AGENT_PROTOCOL_OPENAI | AGENT_FORMAT_CC) {
                return Err("自定义配置格式只能是 openai 或 cc".to_string());
            }
            if !(endpoint.starts_with("https://")
                || endpoint.starts_with("http://localhost")
                || endpoint.starts_with("http://127.0.0.1"))
            {
                return Err("API 地址必须使用 HTTPS；仅本机服务允许 HTTP".to_string());
            }
            endpoint = endpoint.trim_end_matches('/').to_string();
            if model.is_empty() || model.chars().count() > 120 {
                return Err("模型名称不能为空且不能超过 120 个字符".to_string());
            }
        }
        let api_key = raw
            .get("apiKey")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_string();
        parsed.push(AgentProfile {
            id: id.clone(),
            name,
            kind,
            provider,
            format,
            endpoint,
            model,
        });
        keys.push((id, api_key));
    }
    if parsed.is_empty() {
        return Err("至少需要一个 AI 配置".to_string());
    }
    let active = if parsed.iter().any(|profile| profile.id == active) {
        active
    } else {
        parsed[0].id.clone()
    };
    for (id, api_key) in &keys {
        if api_key.is_empty() {
            continue;
        }
        secret_store::set(&app_config::profile_key_account(id), api_key)?;
    }
    let mut next = state.config.lock().map_err(|e| e.to_string())?.clone();
    next.agent.profiles = parsed;
    next.agent.active = active;
    app_config::persist_config(&state, next)?;
    Ok(json!({ "success": true }))
}


/// AI 调试日志：把每次请求的原始响应写入临时目录 mold-agent-debug.log，
/// 便于排查 AI 返回格式/解析问题。仅保留最近 512KB。
pub(crate) fn append_agent_debug_log(question: &str, reply: &agent::AgentReply) {
    let entry = format!(
        "=== {} | Q: {}\nRAW: {}\nANSWER: {}\nCHANGES: {}\n\n",
        chrono::Local::now().format("%Y-%m-%d %H:%M:%S"),
        question.chars().take(150).collect::<String>(),
        reply.raw,
        reply.answer.chars().take(150).collect::<String>(),
        reply.changes.len(),
    );
    let path = std::env::temp_dir().join("mold-agent-debug.log");
    let existing = std::fs::read_to_string(&path).unwrap_or_default();
    let mut content = existing;
    content.push_str(&entry);
    if content.len() > 512 * 1024 {
        content = content.split_off(content.len() - 256 * 1024);
        content.insert_str(0, "=== [log truncated] ===\n");
    }
    let _ = std::fs::write(&path, content);
}


#[tauri::command]
pub(crate) async fn agent_chat(
    app: tauri::AppHandle,
    state: State<'_, AppState>,
    question: String,
    history: Vec<Value>,
    page_context: Option<String>,
) -> Result<Value, String> {
    let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    let config = state.config.lock().map_err(|e| e.to_string())?.clone();
    let profile = active_agent_profile(&config.agent).ok_or_else(|| {
        "尚未配置 AI 服务，请先在「AI 助手」的配置中添加并启用一个配置".to_string()
    })?;
    let provider = profile.provider.clone();
    let protocol = profile_protocol(profile).to_string();
    let endpoint = profile_endpoint(profile)?;
    let model = if profile.model.trim().is_empty() {
        agent_preset(&provider)
            .map(|preset| preset.model.to_string())
            .unwrap_or_default()
    } else {
        profile.model.clone()
    };
    let key_account = app_config::profile_key_account(&profile.id);
    let needs_api_key = agent_preset(&provider)
        .map(|preset| preset.needs_api_key)
        .unwrap_or(true);
    let api_key = if needs_api_key {
        secret_store::get(&key_account)
            .map_err(|error| format!("读取该 AI 配置的 API Key 失败：{}", error))?
    } else {
        String::new() // 免费服务（opencode Zen 等）无需 API Key
    };
    let memory = cloud_agent_memory(&state);
    let knowledge = cloud_agent_knowledge(&state);
    let context = build_agent_context(&file_path, &memory, &knowledge)?;
    let page_context = page_context.unwrap_or_default();
    let question_for_memory = question.clone();
    tauri::async_runtime::spawn_blocking(move || {
        // 流式增量通过 Tauri 事件推送到前端（"agent-stream"，增量以 "r:" 前缀标识推理过程）
        let stream_app = app.clone();
        let on_stream = |chunk: &str| {
            let _ = stream_app.emit("agent-stream", chunk);
        };
        let reply = agent::chat(
            &provider,
            &protocol,
            &endpoint,
            &model,
            &api_key,
            &question,
            &context,
            &page_context,
            &history,
            None,
            Some(&on_stream),
        )?;
        append_agent_debug_log(&question, &reply);
        let changes: Vec<Value> = reply
            .changes
            .into_iter()
            .filter_map(|change| match agent_exec::normalize_agent_change(&file_path, &change) {
                Ok(change) => Some(change),
                Err(error) => {
                    eprintln!("AI 返回了不可执行变更：{}；原始响应：{}", error, reply.raw);
                    None
                }
            })
            .collect();
        Ok(json!({ "answer": reply.answer, "changes": changes, "reasoning": reply.reasoning }))
    })
    .await
    .map_err(|e| format!("执行 AI 查询失败: {}", e))?
    .and_then(|result| {
        // 跨会话记忆：成功后保存本轮问答摘要（question 与 answer 短摘要）
        let answer = result
            .get("answer")
            .and_then(Value::as_str)
            .unwrap_or_default();
        append_agent_memory(&state, &question_for_memory, answer)?;
        Ok(result)
    })
}


/// 保存一轮问答摘要到跨会话记忆（保留最近 30 条），并同步云端 agent_memory。
pub(crate) fn append_agent_memory(
    state: &State<AppState>,
    question: &str,
    answer: &str,
) -> Result<(), String> {
    let now = chrono::Local::now().format("%m-%d %H:%M").to_string();
    let q = question.trim().chars().take(60).collect::<String>();
    let a = answer.trim().chars().take(80).collect::<String>();
    let mut next = state.config.lock().map_err(|e| e.to_string())?.clone();
    let entry = format!("[{}] 问:{} | 答:{}", now, q, a);
    next.agent_memory.push(entry.clone());
    if next.agent_memory.len() > 30 {
        next.agent_memory = next.agent_memory.split_off(next.agent_memory.len() - 30);
    }
    app_config::persist_config(state, next)?;
    // 云端推送（失败不阻断：本地已写入，后续读取会从云端拉取）。
    let client = state.supabase_client.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let _ = client.push_agent_memory(&entry);
    });
    Ok(())
}


/// 读取 AI 知识库：云端 agent_knowledge 表优先，失败回退本地 config。
pub(crate) fn cloud_agent_knowledge(state: &State<'_, AppState>) -> Vec<String> {
    let client = state.supabase_client.clone();
    match client.pull_agent_knowledge() {
        Ok(items) => items,
        Err(_) => state
            .config
            .lock()
            .map(|c| c.agent_knowledge.clone())
            .unwrap_or_default(),
    }
}


/// 读取 AI 跨会话记忆：云端 agent_memory 表优先（取最近 30 条），失败回退本地 config。
pub(crate) fn cloud_agent_memory(state: &State<'_, AppState>) -> Vec<String> {
    let client = state.supabase_client.clone();
    match client.pull_agent_memory(30) {
        Ok(items) => items,
        Err(_) => state
            .config
            .lock()
            .map(|c| c.agent_memory.clone())
            .unwrap_or_default(),
    }
}


/// 读取 AI 知识库条目（云端 agent_knowledge 表为真源，PC/移动端共用；
/// 云端不可用时回退本地 config，WebDAV 仍会跨电脑同步兜底）。
#[tauri::command]
pub(crate) fn get_agent_knowledge(state: State<AppState>) -> Result<Value, String> {
    let client = state.supabase_client.clone();
    match client.pull_agent_knowledge() {
        Ok(items) => {
            // 云端成功：回写本地 config 兜底
            let mut next = state.config.lock().map_err(|e| e.to_string())?.clone();
            if next.agent_knowledge != items {
                next.agent_knowledge = items.clone();
                let _ = app_config::persist_config(&state, next);
            }
            Ok(json!({ "items": items }))
        }
        Err(_) => {
            // 云端不可用：回退本地
            let config = state.config.lock().map_err(|e| e.to_string())?.clone();
            Ok(json!({ "items": config.agent_knowledge }))
        }
    }
}


/// 添加一条 AI 知识库条目（云端 + 本地；去重；最多保留 100 条）。
#[tauri::command]
pub(crate) async fn add_agent_knowledge(
    state: State<'_, AppState>,
    entry: String,
) -> Result<Value, String> {
    let entry = entry.trim().to_string();
    if entry.is_empty() {
        return Err("知识条目不能为空".to_string());
    }
    let client = state.supabase_client.clone();
    let mut next = state.config.lock().map_err(|e| e.to_string())?.clone();
    if next.agent_knowledge.contains(&entry) {
        return Err("该条目已存在，无需重复添加".to_string());
    }
    next.agent_knowledge.push(entry.clone());
    if next.agent_knowledge.len() > 100 {
        next.agent_knowledge = next.agent_knowledge.split_off(next.agent_knowledge.len() - 100);
    }
    let count = next.agent_knowledge.len();
    app_config::persist_config(&state, next)?;
    // 云端推送（失败不阻断：本地已写入，恢复后下一次读取会重新拉云端）
    tauri::async_runtime::spawn_blocking(move || {
        let _ = client.push_agent_knowledge(&entry);
    });
    Ok(json!({ "success": true, "count": count }))
}


/// 删除一条 AI 知识库条目（按索引；云端 + 本地）。
#[tauri::command]
pub(crate) async fn remove_agent_knowledge(
    state: State<'_, AppState>,
    index: usize,
) -> Result<Value, String> {
    let mut next = state.config.lock().map_err(|e| e.to_string())?.clone();
    if index >= next.agent_knowledge.len() {
        return Err(format!("索引 {} 越界（当前共 {} 条）", index, next.agent_knowledge.len()));
    }
    let removed = next.agent_knowledge.remove(index);
    app_config::persist_config(&state, next)?;
    let client = state.supabase_client.clone();
    let entry = removed.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let _ = client.delete_agent_knowledge(&entry);
    });
    Ok(json!({ "success": true, "removed": removed }))
}


/// 按条目原文删除一条 AI 知识库条目（精确匹配；云端 + 本地）。
#[tauri::command]
pub(crate) async fn remove_agent_knowledge_entry(
    state: State<'_, AppState>,
    entry: String,
) -> Result<Value, String> {
    let entry = entry.trim().to_string();
    if entry.is_empty() {
        return Err("知识库删除条目 entry 不能为空".to_string());
    }
    let mut next = state.config.lock().map_err(|e| e.to_string())?.clone();
    let index = next
        .agent_knowledge
        .iter()
        .position(|item| item == &entry)
        .ok_or_else(|| format!("知识库中未找到与「{}」完全一致的条目，无法删除", entry))?;
    let removed = next.agent_knowledge.remove(index);
    let count = next.agent_knowledge.len();
    app_config::persist_config(&state, next)?;
    let client = state.supabase_client.clone();
    let entry = removed.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let _ = client.delete_agent_knowledge(&entry);
    });
    Ok(json!({ "success": true, "removed": removed, "count": count }))
}


/// 读取 AI 助手指定会话的全部消息（云端 agent_chat_messages 表，PC/移动端共用）。
#[tauri::command]
pub(crate) async fn get_agent_conversation(
    state: State<'_, AppState>,
    session_id: String,
) -> Result<Value, String> {
    let client = state.supabase_client.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let rows = client.pull_agent_messages(&session_id)?;
        let messages: Vec<Value> = rows
            .into_iter()
            .map(|row| {
                json!({
                    "role": row.get("role").cloned().unwrap_or_default(),
                    "content": row.get("content").cloned().unwrap_or_default(),
                    "reasoning": row.get("reasoning").and_then(|v| {
                        if v.is_empty() { None } else { Some(v.clone()) }
                    }),
                    "createdAt": row.get("createdAt").cloned().unwrap_or_default(),
                })
            })
            .collect();
        Ok(json!({ "messages": messages }))
    })
    .await
    .map_err(|e| format!("执行 AI 会话拉取失败: {}", e))?
}


/// 追加一条 AI 会话消息到云端（PC/移动端共用同一会话表）。
#[tauri::command]
pub(crate) async fn append_agent_conversation(
    state: State<'_, AppState>,
    session_id: String,
    role: String,
    content: String,
    reasoning: Option<String>,
) -> Result<Value, String> {
    if role.is_empty() || content.is_empty() {
        return Err("会话消息 role 或 content 不能为空".to_string());
    }
    let client = state.supabase_client.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let mut row = std::collections::HashMap::new();
        // ID：云端 next_id 分配（CH 前缀），失败回退时间戳。
        let id = match client.next_id_for_agent_chat() {
            Ok(id) if !id.is_empty() => id,
            _ => format!("CH{}", chrono::Local::now().timestamp_millis()),
        };
        row.insert("id".to_string(), id.clone());
        row.insert("sessionId".to_string(), session_id);
        row.insert("role".to_string(), role);
        row.insert("content".to_string(), content);
        row.insert(
            "createdAt".to_string(),
            chrono::Local::now().to_rfc3339(),
        );
        if let Some(r) = reasoning {
            if !r.trim().is_empty() {
                row.insert("reasoning".to_string(), r);
            }
        }
        client.push_agent_message(&row)?;
        Ok(json!({ "success": true, "id": id.clone() }))
    })
    .await
    .map_err(|e| format!("追加 AI 会话消息失败: {}", e))?
}


/// 清空 AI 助手指定会话（PC/移动端共用同一会话表）。
#[tauri::command]
pub(crate) async fn clear_agent_conversation(
    state: State<'_, AppState>,
    session_id: String,
) -> Result<Value, String> {
    let client = state.supabase_client.clone();
    tauri::async_runtime::spawn_blocking(move || {
        client.clear_agent_messages(&session_id)?;
        Ok(json!({ "success": true }))
    })
    .await
    .map_err(|e| format!("清空 AI 会话失败: {}", e))?
}


/// 对比 Excel 文件与当前数据库，返回各业务表的差异（新增/修改/缺失/无变化）。
#[tauri::command]
pub(crate) fn compare_excel(state: State<AppState>, xlsx_path: String) -> Result<Value, String> {
    let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    excel::compare_xlsx_with_db(&xlsx_path, &file_path)
}


/// 构建 Excel 文件数据上下文：只做 Excel -> JSON 格式转换，不预处理差异。
/// 所有识别到的业务表、所有原始行完整交给 AI。
pub(crate) fn build_excel_context(xlsx_path: &str) -> Result<String, String> {
    let sheets = excel::list_excel_sheets(xlsx_path)?;
    if sheets.is_empty() {
        return Err("Excel 中未识别到系统支持的业务表".to_string());
    }
    let mut data = serde_json::Map::new();
    let mut totals = serde_json::Map::new();
    let mut sources = serde_json::Map::new();
    for info in &sheets {
        if info.system_calculated {
            continue;
        }
        let table = info.table.clone();
        let rows = excel::read_xlsx_all(xlsx_path, &info.name)?;
        totals.insert(table.clone(), json!(rows.len()));
        sources.insert(table.clone(), json!(info.name));
        data.insert(table, serde_json::to_value(rows).unwrap_or(json!([])));
    }
    let file_name = Path::new(xlsx_path)
        .file_name()
        .map(|name| name.to_string_lossy().to_string())
        .unwrap_or_else(|| xlsx_path.to_string());
    serde_json::to_string(&json!({
        "excelFile": file_name,
        "excelData": data,
        "excelTotals": totals,
        "excelSourceSheets": sources
    }))
    .map_err(|e| format!("Excel 转 JSON 失败: {}", e))
}


/// 直接把 Excel 文件原始数据交给 AI 分析（不做差异预处理），
/// 系统数据上下文与 Excel 数据上下文一并注入，AI 自行对比并给出建议（可通过 changes 执行）。
#[tauri::command]
pub(crate) async fn agent_analyze_excel(
    app: tauri::AppHandle,
    state: State<'_, AppState>,
    xlsx_path: String,
    history: Vec<Value>,
    page_context: Option<String>,
) -> Result<Value, String> {
    let file_path = state.file_path.lock().map_err(|e| e.to_string())?.clone();
    let config = state.config.lock().map_err(|e| e.to_string())?.clone();
    let profile = active_agent_profile(&config.agent).ok_or_else(|| {
        "尚未配置 AI 服务，请先在「AI 助手」的配置中添加并启用一个配置".to_string()
    })?;
    let provider = profile.provider.clone();
    let protocol = profile_protocol(profile).to_string();
    let endpoint = profile_endpoint(profile)?;
    let model = if profile.model.trim().is_empty() {
        agent_preset(&provider)
            .map(|preset| preset.model.to_string())
            .unwrap_or_default()
    } else {
        profile.model.clone()
    };
    let key_account = app_config::profile_key_account(&profile.id);
    let needs_api_key = agent_preset(&provider)
        .map(|preset| preset.needs_api_key)
        .unwrap_or(true);
    let api_key = if needs_api_key {
        secret_store::get(&key_account)
            .map_err(|error| format!("读取该 AI 配置的 API Key 失败：{}", error))?
    } else {
        String::new() // 免费服务（opencode Zen 等）无需 API Key
    };
    let memory = cloud_agent_memory(&state);
    let knowledge = cloud_agent_knowledge(&state);
    let system_context_text = build_agent_context(&file_path, &memory, &knowledge)?;
    let excel_context_text = build_excel_context(&xlsx_path)?;
    // 合并为单个合法 JSON 对象。不能把两个 JSON 字符串直接换行拼接——模型可能只解析第一段而忽略 Excel。
    let mut system_value: Value = serde_json::from_str(&system_context_text)
        .map_err(|e| format!("解析系统数据上下文失败: {}", e))?;
    let excel_value: Value = serde_json::from_str(&excel_context_text)
        .map_err(|e| format!("解析 Excel 数据上下文失败: {}", e))?;
    let system_object = system_value
        .as_object_mut()
        .ok_or_else(|| "系统数据上下文格式异常".to_string())?;
    if let Some(excel_data) = excel_value.get("excelData") {
        system_object.insert("excelData".to_string(), excel_data.clone());
    }
    if let Some(excel_totals) = excel_value.get("excelTotals") {
        system_object.insert("excelTotals".to_string(), excel_totals.clone());
    }
    let full_context = serde_json::to_string(&system_value)
        .map_err(|e| format!("序列化完整分析上下文失败: {}", e))?;
    let excel_context_summary = excel_value.get("excelTotals").cloned().unwrap_or(json!({}));
    eprintln!(
        "Excel AI 分析上下文已构建：文件={}，总字符={}，Excel 表行数={}",
        xlsx_path,
        full_context.chars().count(),
        excel_context_summary
    );
    let page_context = page_context.unwrap_or_default();
    let file_name = Path::new(&xlsx_path)
        .file_name()
        .map(|name| name.to_string_lossy().to_string())
        .unwrap_or_else(|| xlsx_path.clone());
    let question_for_memory = format!("分析 Excel 文件「{}」与系统数据差异", file_name);
    tauri::async_runtime::spawn_blocking(move || {
        let stream_app = app.clone();
        let on_stream = |chunk: &str| {
            let _ = stream_app.emit("agent-stream", chunk);
        };
        let question = format!(
            "请分析用户上传的 Excel 文件「{}」：对比其中的数据与当前系统数据，找出差异（新增/更新/缺失）、可疑重复，并给出处理建议。",
            file_name
        );
        let reply = agent::chat(
            &provider,
            &protocol,
            &endpoint,
            &model,
            &api_key,
            &question,
            &full_context,
            &page_context,
            &history,
            Some(agent::EXCEL_ANALYSIS_SYSTEM_PROMPT),
            Some(&on_stream),
        )?;
        append_agent_debug_log(&question, &reply);
        let changes: Vec<Value> = reply
            .changes
            .into_iter()
            .filter_map(|change| match agent_exec::normalize_agent_change(&file_path, &change) {
                Ok(change) => Some(change),
                Err(error) => {
                    eprintln!("AI 返回了不可执行变更：{}；原始响应：{}", error, reply.raw);
                    None
                }
            })
            .collect();
        Ok(json!({ "answer": reply.answer, "changes": changes, "reasoning": reply.reasoning }))
    })
    .await
    .map_err(|e| format!("执行 Excel 分析失败: {}", e))?
    .and_then(|result| {
        let answer = result
            .get("answer")
            .and_then(Value::as_str)
            .unwrap_or_default();
        append_agent_memory(&state, &question_for_memory, answer)?;
        Ok(result)
    })
}
