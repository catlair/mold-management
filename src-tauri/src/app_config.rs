//! 应用配置：Config / AppState、Agent 与 WebDAV 配置结构、加载保存与凭据解析。
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use crate::{secret_store, storage, supabase, webdav_sync};

#[derive(Serialize, Deserialize, Clone, Default)]
#[serde(default)]
pub(crate) struct WebDavConfig {
    pub(crate) url: String,
    pub(crate) remote_path: String,
    pub(crate) username_encrypted: String,
    pub(crate) password_encrypted: String,
    pub(crate) auto_upload_on_start: bool,
    pub(crate) auto_upload_on_exit: bool,
    pub(crate) last_etag: Option<String>,
    pub(crate) last_uploaded_at: Option<String>,
    pub(crate) last_downloaded_at: Option<String>,
}


/// AI 助手配置：多份配置档案 + 当前启用项。
#[derive(Serialize, Deserialize, Clone, Default)]
#[serde(default)]
pub(crate) struct AgentConfig {
    /// 全部配置档案（内置或自定义）
    pub(crate) profiles: Vec<AgentProfile>,
    /// 当前启用的档案 id
    pub(crate) active: String,
}


/// 单份 AI 配置档案。
/// kind = "builtin"：provider 为内置服务商（opencode-zen/deepseek/glm/openai/anthropic/qwen/gemini），
///   endpoint 由后端预设，只需提供 API Key，model 可按需选择/修改；
/// kind = "custom"：format 为 "openai"（OpenAI Chat Completions）或 "cc"（Anthropic Messages，Claude Code 兼容），
///   endpoint/model 由用户填写。
#[derive(Serialize, Deserialize, Clone)]
#[serde(default)]
pub(crate) struct AgentProfile {
    pub(crate) id: String,
    pub(crate) name: String,
    pub(crate) kind: String,
    pub(crate) provider: String,
    pub(crate) format: String,
    pub(crate) endpoint: String,
    pub(crate) model: String,
}


impl Default for AgentProfile {
    fn default() -> Self {
        Self {
            id: String::new(),
            name: String::new(),
            kind: "builtin".to_string(),
            provider: AGENT_PROVIDER_OPENCODE_ZEN_FREE.to_string(),
            format: AGENT_PROTOCOL_OPENAI.to_string(),
            endpoint: String::new(),
            model: "hy3-free".to_string(),
        }
    }
}



pub(crate) const AGENT_PROVIDER_GLM: &str = "glm";

pub(crate) const AGENT_PROVIDER_OPENAI: &str = "openai";

pub(crate) const AGENT_PROVIDER_ANTHROPIC: &str = "anthropic";

pub(crate) const AGENT_PROVIDER_DEEPSEEK: &str = "deepseek";

pub(crate) const AGENT_PROVIDER_QWEN: &str = "qwen";

pub(crate) const AGENT_PROVIDER_GEMINI: &str = "gemini";

pub(crate) const AGENT_PROVIDER_CUSTOM_ANTHROPIC: &str = "custom-anthropic";
/// 内置 opencode Zen 服务商（OpenAI 兼容，同一网关地址）。
/// 拆分为两个选项：需 Key 版（付费模型）与免费版（免费模型，无需 API Key）。

pub(crate) const AGENT_PROVIDER_OPENCODE_ZEN: &str = "opencode-zen";

pub(crate) const AGENT_PROVIDER_OPENCODE_ZEN_FREE: &str = "opencode-zen-free";
/// 自定义配置的协议格式：cc = Anthropic Messages（Claude Code 兼容）。

pub(crate) const AGENT_FORMAT_CC: &str = "cc";

pub(crate) const OPENCODE_ZEN_BASE: &str = "https://opencode.ai/zen/v1";

pub(crate) const OPENCODE_ZEN_ENDPOINT: &str = "https://opencode.ai/zen/v1/chat/completions";

pub(crate) const AGENT_PROTOCOL_OPENAI: &str = "openai";

pub(crate) const AGENT_PROTOCOL_RESPONSES: &str = "responses";

pub(crate) const AGENT_PROTOCOL_ANTHROPIC: &str = "anthropic";
pub(crate) const AGENT_PROTOCOL_GEMINI: &str = "gemini";


#[derive(Clone, Copy)]
pub(crate) struct ZenModelPreset {
    pub(crate) id: &'static str,
    pub(crate) label: &'static str,
    pub(crate) protocol: &'static str,
    pub(crate) free: bool,
}


/// OpenCode Zen 模型注册表（显示名、模型 ID、协议、是否免费）。
/// 请求端点由协议自动推导，不要求用户手填。
pub(crate) const OPENCODE_ZEN_MODELS: &[ZenModelPreset] = &[
    ZenModelPreset {
        id: "gpt-5.6-sol",
        label: "GPT 5.6 Sol",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.6-terra",
        label: "GPT 5.6 Terra",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.6-luna",
        label: "GPT 5.6 Luna",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.5",
        label: "GPT 5.5",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.5-pro",
        label: "GPT 5.5 Pro",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.4",
        label: "GPT 5.4",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.4-pro",
        label: "GPT 5.4 Pro",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.4-mini",
        label: "GPT 5.4 Mini",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.4-nano",
        label: "GPT 5.4 Nano",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.3-codex",
        label: "GPT 5.3 Codex",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.3-codex-spark",
        label: "GPT 5.3 Codex Spark",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.2",
        label: "GPT 5.2",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.2-codex",
        label: "GPT 5.2 Codex",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.1",
        label: "GPT 5.1",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.1-codex",
        label: "GPT 5.1 Codex",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.1-codex-max",
        label: "GPT 5.1 Codex Max",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5.1-codex-mini",
        label: "GPT 5.1 Codex Mini",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5",
        label: "GPT 5",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5-codex",
        label: "GPT 5 Codex",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "gpt-5-nano",
        label: "GPT 5 Nano",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "grok-4.5",
        label: "Grok 4.5",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "grok-build-0.1",
        label: "Grok Build 0.1",
        protocol: AGENT_PROTOCOL_RESPONSES,
        free: false,
    },
    ZenModelPreset {
        id: "claude-fable-5",
        label: "Claude Fable 5",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "claude-opus-5",
        label: "Claude Opus 5",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "claude-opus-4-8",
        label: "Claude Opus 4.8",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "claude-opus-4-7",
        label: "Claude Opus 4.7",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "claude-opus-4-6",
        label: "Claude Opus 4.6",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "claude-opus-4-5",
        label: "Claude Opus 4.5",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "claude-sonnet-5",
        label: "Claude Sonnet 5",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "claude-sonnet-4-6",
        label: "Claude Sonnet 4.6",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "claude-sonnet-4-5",
        label: "Claude Sonnet 4.5",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "claude-haiku-4-5",
        label: "Claude Haiku 4.5",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "qwen3.7-max",
        label: "Qwen3.7 Max",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "qwen3.7-plus",
        label: "Qwen3.7 Plus",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "qwen3.6-plus",
        label: "Qwen3.6 Plus",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "qwen3.5-plus",
        label: "Qwen3.5 Plus",
        protocol: AGENT_PROTOCOL_ANTHROPIC,
        free: false,
    },
    ZenModelPreset {
        id: "gemini-3.6-flash",
        label: "Gemini 3.6 Flash",
        protocol: AGENT_PROTOCOL_GEMINI,
        free: false,
    },
    ZenModelPreset {
        id: "gemini-3.5-flash",
        label: "Gemini 3.5 Flash",
        protocol: AGENT_PROTOCOL_GEMINI,
        free: false,
    },
    ZenModelPreset {
        id: "gemini-3.5-flash-lite",
        label: "Gemini 3.5 Flash Lite",
        protocol: AGENT_PROTOCOL_GEMINI,
        free: false,
    },
    ZenModelPreset {
        id: "gemini-3.1-pro",
        label: "Gemini 3.1 Pro",
        protocol: AGENT_PROTOCOL_GEMINI,
        free: false,
    },
    ZenModelPreset {
        id: "gemini-3-flash",
        label: "Gemini 3 Flash",
        protocol: AGENT_PROTOCOL_GEMINI,
        free: false,
    },
    ZenModelPreset {
        id: "deepseek-v4-pro",
        label: "DeepSeek V4 Pro",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "deepseek-v4-flash",
        label: "DeepSeek V4 Flash",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "minimax-m3",
        label: "MiniMax M3",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "minimax-m2.7",
        label: "MiniMax M2.7",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "minimax-m2.5",
        label: "MiniMax M2.5",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "glm-5.2",
        label: "GLM 5.2",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "glm-5.1",
        label: "GLM 5.1",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "glm-5",
        label: "GLM 5",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "kimi-k2.5",
        label: "Kimi K2.5",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "kimi-k2.6",
        label: "Kimi K2.6",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "kimi-k2.7-code",
        label: "Kimi K2.7 Code",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "kimi-k3",
        label: "Kimi K3",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: false,
    },
    ZenModelPreset {
        id: "big-pickle",
        label: "Big Pickle",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: true,
    },
    ZenModelPreset {
        id: "mimo-v2.5-free",
        label: "MiMo-V2.5 Free",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: true,
    },
    ZenModelPreset {
        id: "laguna-s-2.1-free",
        label: "Laguna S 2.1 Free",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: true,
    },
    ZenModelPreset {
        id: "ling-3.0-tiny-free",
        label: "Ling-3.0-tiny Free",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: true,
    },
    ZenModelPreset {
        id: "longcat-2.0-free",
        label: "LongCat-2.0 Free",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: true,
    },
    ZenModelPreset {
        id: "north-mini-code-free",
        label: "North Mini Code Free",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: true,
    },
    // 实测可用免费模型排前（2026-08-30：deepseek-v4-flash-free 上游已下线不可用）
    ZenModelPreset {
        id: "hy3-free",
        label: "Hy3 Free",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: true,
    },
    ZenModelPreset {
        id: "mimo-v2.5-free",
        label: "MiMo-V2.5 Free",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: true,
    },
    ZenModelPreset {
        id: "ling-3.0-flash-fin-free",
        label: "Ling-3.0-flash-fin Free",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: true,
    },
    ZenModelPreset {
        id: "nemotron-3-ultra-free",
        label: "Nemotron 3 Ultra Free",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: true,
    },
    ZenModelPreset {
        id: "deepseek-v4-flash-free",
        label: "DeepSeek V4 Flash Free",
        protocol: AGENT_PROTOCOL_OPENAI,
        free: true,
    },
];


pub(crate) fn zen_model(model: &str) -> Option<&'static ZenModelPreset> {
    OPENCODE_ZEN_MODELS
        .iter()
        .find(|preset| preset.id == model.trim())
}


pub(crate) fn zen_endpoint(protocol: &str) -> String {
    match protocol {
        AGENT_PROTOCOL_RESPONSES => format!("{}/responses", OPENCODE_ZEN_BASE),
        AGENT_PROTOCOL_ANTHROPIC => format!("{}/messages", OPENCODE_ZEN_BASE),
        AGENT_PROTOCOL_GEMINI => OPENCODE_ZEN_BASE.to_string(),
        _ => format!("{}/chat/completions", OPENCODE_ZEN_BASE),
    }
}


pub(crate) fn zen_models_json(free_only: bool) -> Value {
    Value::Array(
        OPENCODE_ZEN_MODELS
            .iter()
            .filter(|preset| !free_only || preset.free)
            .map(|preset| {
                json!({
                    "id": preset.id,
                    "label": preset.label,
                    "protocol": preset.protocol,
                    "free": preset.free,
                })
            })
            .collect(),
    )
}


pub(crate) struct AgentPreset {
    pub(crate) endpoint: &'static str,
    pub(crate) model: &'static str,
    pub(crate) protocol: &'static str,
    pub(crate) key_account: &'static str,
    /// 是否需要 API Key（false = 免费服务，如 opencode Zen，无需填写 Key）
    pub(crate) needs_api_key: bool,
}


pub(crate) fn agent_preset(provider: &str) -> Option<AgentPreset> {
    match provider {
        AGENT_PROVIDER_GLM => Some(AgentPreset {
            endpoint: "https://open.bigmodel.cn/api/paas/v4/chat/completions",
            model: "glm-4.7-flash",
            protocol: AGENT_PROTOCOL_OPENAI,
            key_account: secret_store::AGENT_GLM_API_KEY,
            needs_api_key: true,
        }),
        AGENT_PROVIDER_OPENAI => Some(AgentPreset {
            endpoint: "https://api.openai.com/v1",
            model: "gpt-4.1-mini",
            protocol: AGENT_PROTOCOL_OPENAI,
            key_account: secret_store::AGENT_OPENAI_API_KEY,
            needs_api_key: true,
        }),
        AGENT_PROVIDER_ANTHROPIC => Some(AgentPreset {
            endpoint: "https://api.anthropic.com/v1/messages",
            model: "claude-sonnet-4-6",
            protocol: AGENT_PROTOCOL_ANTHROPIC,
            key_account: secret_store::AGENT_ANTHROPIC_API_KEY,
            needs_api_key: true,
        }),
        AGENT_PROVIDER_DEEPSEEK => Some(AgentPreset {
            endpoint: "https://api.deepseek.com",
            model: "deepseek-v4-flash",
            protocol: AGENT_PROTOCOL_OPENAI,
            key_account: secret_store::AGENT_DEEPSEEK_API_KEY,
            needs_api_key: true,
        }),
        AGENT_PROVIDER_QWEN => Some(AgentPreset {
            endpoint: "https://dashscope.aliyuncs.com/compatible-mode/v1",
            model: "qwen-plus",
            protocol: AGENT_PROTOCOL_OPENAI,
            key_account: secret_store::AGENT_QWEN_API_KEY,
            needs_api_key: true,
        }),
        AGENT_PROVIDER_GEMINI => Some(AgentPreset {
            endpoint: "https://generativelanguage.googleapis.com/v1beta",
            model: "gemini-3.6-flash",
            protocol: AGENT_PROTOCOL_GEMINI,
            key_account: secret_store::AGENT_GEMINI_API_KEY,
            needs_api_key: true,
        }),
        AGENT_PROVIDER_OPENCODE_ZEN => Some(AgentPreset {
            endpoint: OPENCODE_ZEN_ENDPOINT,
            model: "deepseek-v4-flash",
            protocol: AGENT_PROTOCOL_OPENAI,
            key_account: secret_store::AGENT_API_KEY,
            needs_api_key: true,
        }),
        AGENT_PROVIDER_OPENCODE_ZEN_FREE => Some(AgentPreset {
            endpoint: OPENCODE_ZEN_ENDPOINT,
            model: "hy3-free",
            protocol: AGENT_PROTOCOL_OPENAI,
            key_account: secret_store::AGENT_API_KEY,
            needs_api_key: false,
        }),
        _ => None,
    }
}


#[derive(Serialize, Deserialize, Clone)]
pub(crate) struct Config {
    pub(crate) file_path: Option<String>,
    #[serde(default = "default_backup_count")]
    pub(crate) backup_count: usize,
    #[serde(default)]
    pub(crate) backup_path: Option<String>,
    #[serde(default)]
    pub(crate) allow_delete: bool,
    /// 离线模式：完全离线使用——暂停云端同步/拉取/推送与更新检查，数据只写本地
    /// （云端写入进 outbox 排队但不发送），关闭离线模式后统一补推。
    #[serde(default)]
    pub(crate) offline_mode: bool,
    #[serde(default = "default_die_machine_types")]
    pub(crate) die_machine_types: Vec<String>,
    #[serde(default = "default_punch_specs")]
    pub(crate) punch_specs: Vec<String>,
    #[serde(default)]
    pub(crate) agent: AgentConfig,
    /// AI 跨会话记忆：最近若干轮问答摘要（注入后续请求上下文）
    #[serde(default)]
    pub(crate) agent_memory: Vec<String>,
    /// AI 知识库：主人确认沉淀的业务知识条目（随 WebDAV 同步，注入 AI 上下文）
    #[serde(default)]
    pub(crate) agent_knowledge: Vec<String>,
    #[serde(default)]
    pub(crate) webdav: WebDavConfig,
    /// Supabase 双写同步配置（云端真源，本地为副本）。
    #[serde(default)]
    pub(crate) supabase: supabase::SupabaseConfig,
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
    pub(crate) webdav_operation: Mutex<()>,
    /// Supabase 双写同步客户端（云端真源）。
    pub(crate) supabase_client: supabase::SupabaseClient,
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


/// 离线模式全局开关：同步线程/排水线程无锁读取（set_offline_mode 命令与启动时写入）。
pub(crate) static OFFLINE_MODE: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

pub(crate) fn offline_mode_enabled() -> bool {
    OFFLINE_MODE.load(std::sync::atomic::Ordering::Relaxed)
}

pub(crate) fn set_offline_mode_enabled(on: bool) {
    OFFLINE_MODE.store(on, std::sync::atomic::Ordering::Relaxed);
}

pub(crate) fn normalized_string(path: &Path) -> String {
    normalize_path(path).to_string_lossy().to_string()
}


pub(crate) fn load_config(config_path: &Path) -> Config {
    if let Ok(content) = fs::read_to_string(config_path) {
        let mut config = serde_json::from_str::<Config>(&content).unwrap_or(Config {
            file_path: None,
            backup_count: 10,
            backup_path: None,
            allow_delete: false,
            offline_mode: false,
            die_machine_types: default_die_machine_types(),
            punch_specs: default_punch_specs(),
            agent: AgentConfig::default(),
            agent_memory: Vec::new(),
            agent_knowledge: Vec::new(),
            webdav: WebDavConfig::default(),
            supabase: supabase::SupabaseConfig::default(),
        });
        migrate_legacy_agent_config(&mut config, &content);
        config
    } else {
        Config {
            file_path: None,
            backup_count: 10,
            backup_path: None,
            allow_delete: false,
            offline_mode: false,
            die_machine_types: default_die_machine_types(),
            punch_specs: default_punch_specs(),
            agent: AgentConfig::default(),
            agent_memory: Vec::new(),
            agent_knowledge: Vec::new(),
            webdav: WebDavConfig::default(),
            supabase: supabase::SupabaseConfig::default(),
        }
    }
}


/// 旧版单份 agent 配置（provider/endpoint/model/api_key_encrypted）迁移为配置档案。
/// 旧 API Key 若已存在系统凭据库则复制到新档案账户；DPAPI 密文无法解密时由用户重新填写。
pub(crate) fn migrate_legacy_agent_config(config: &mut Config, raw_content: &str) {
    if !config.agent.profiles.is_empty() {
        return;
    }
    let Ok(root) = serde_json::from_str::<Value>(raw_content) else {
        return;
    };
    let Some(legacy) = root.get("agent") else {
        return;
    };
    let provider = legacy
        .get("provider")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    let endpoint = legacy
        .get("endpoint")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    let model = legacy
        .get("model")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim()
        .to_string();
    if provider.is_empty() && endpoint.is_empty() && model.is_empty() {
        return;
    }
    let kind = if agent_preset(&provider).is_some() {
        "builtin".to_string()
    } else {
        "custom".to_string()
    };
    let format = if kind == "custom" && provider == AGENT_PROVIDER_CUSTOM_ANTHROPIC {
        AGENT_FORMAT_CC.to_string()
    } else {
        AGENT_PROTOCOL_OPENAI.to_string()
    };
    let id = format!("legacy-{}", provider);
    let legacy_key_account = if kind == "builtin" {
        agent_preset(&provider)
            .map(|preset| preset.key_account.to_string())
            .unwrap_or_default()
    } else if provider == AGENT_PROVIDER_CUSTOM_ANTHROPIC {
        secret_store::AGENT_CUSTOM_ANTHROPIC_API_KEY.to_string()
    } else {
        secret_store::AGENT_API_KEY.to_string()
    };
    if let Ok(key) = secret_store::get(&legacy_key_account) {
        let _ = secret_store::set(&profile_key_account(&id), &key);
    }
    // 兼容旧版 DPAPI 密文：仅 Windows 且可解密时迁移
    if let Some(encrypted) = legacy
        .get("api_key_encrypted")
        .and_then(Value::as_str)
        .filter(|value| !value.is_empty())
    {
        if let Ok(key) = secret_store::unprotect_legacy(encrypted) {
            let _ = secret_store::set(&profile_key_account(&id), &key);
        }
    }
    config.agent.profiles.push(AgentProfile {
        id: id.clone(),
        name: String::new(),
        kind,
        provider,
        format,
        endpoint,
        model,
    });
    config.agent.active = id;
}


pub(crate) fn save_config(config_path: &Path, config: &Config) -> Result<(), String> {
    storage::atomic_write_json(config_path, config)
        .map_err(|e| format!("保存应用配置失败「{}」: {}", config_path.display(), e))
}


pub(crate) fn mask_username(username: &str) -> String {
    let username = username.trim();
    if let Some((name, domain)) = username.split_once('@') {
        let first = name.chars().next().unwrap_or('*');
        return format!("{}***@{}", first, domain);
    }
    let first = username.chars().next().unwrap_or('*');
    format!("{}***", first)
}


pub(crate) fn read_webdav_secret(config: &Config) -> Result<(String, String), String> {
    if let Ok(stored) = secret_store::get(secret_store::WEBDAV_CREDENTIALS) {
        let value: Value = serde_json::from_str(&stored)
            .map_err(|e| format!("解析系统凭据库中的 WebDAV 凭据失败: {}", e))?;
        let username = value
            .get("username")
            .and_then(Value::as_str)
            .unwrap_or_default();
        let password = value
            .get("password")
            .and_then(Value::as_str)
            .unwrap_or_default();
        if !username.is_empty() && !password.is_empty() {
            return Ok((username.to_string(), password.to_string()));
        }
    }
    if !config.webdav.username_encrypted.is_empty() && !config.webdav.password_encrypted.is_empty()
    {
        return Ok((
            secret_store::unprotect_legacy(&config.webdav.username_encrypted)?,
            secret_store::unprotect_legacy(&config.webdav.password_encrypted)?,
        ));
    }
    Err("WebDAV 凭据尚未保存到系统凭据库".to_string())
}


pub(crate) fn resolved_webdav_credentials(config: &Config) -> Result<webdav_sync::Credentials, String> {
    if let Ok((username, password)) = read_webdav_secret(config) {
        return Ok(webdav_sync::Credentials {
            url: config.webdav.url.clone(),
            remote_path: config.webdav.remote_path.clone(),
            username,
            password,
        });
    }
    let mut development = webdav_sync::development_credentials().ok_or_else(|| {
        "WebDAV 尚未配置；开发环境可使用项目根目录 .dev，正式使用请在设置页保存凭据".to_string()
    })?;
    if !config.webdav.url.is_empty() {
        development.url = config.webdav.url.clone();
    }
    if !config.webdav.remote_path.is_empty() {
        development.remote_path = config.webdav.remote_path.clone();
    }
    Ok(development)
}


pub(crate) fn persist_config(state: &AppState, next: Config) -> Result<(), String> {
    let mut config = state.config.lock().map_err(|e| e.to_string())?;
    let config_path = state.config_path.lock().map_err(|e| e.to_string())?;
    save_config(&config_path, &next)?;
    *config = next;
    Ok(())
}

/// 每份配置的 API Key 在系统凭据库中的独立账户名。
pub(crate) fn profile_key_account(id: &str) -> String {
    format!("agent-profile-{}", id)
}

