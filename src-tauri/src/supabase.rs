//! Supabase（PostgREST）双写同步客户端。
//!
//! 架构：云端 Supabase Postgres 为真源，本地 SQLite 为副本。
//! 桌面端写本地 SQLite 后，通过本模块把变更推送到云端；启动时增量拉取合并。
//! 云端不可用时本地写入照常，待恢复后补推（outbox 由调用方/后台任务累积）。

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use chrono;
use serde_json::{json, Value};
use serde::{Deserialize, Serialize};

/// 登录会话持久化文件内容（存配置目录，供重启后恢复登录，免重复输入）。
#[derive(Debug, Clone, Serialize, Deserialize)]
struct SessionFile {
    email: String,
    access_token: String,
    refresh_token: String,
    expires_at_unix: Option<u64>,
}

/// 从会话文件恢复登录态（access_token 过期时由 auth_bearer 自动 refresh）。
fn load_session(path: &Path) -> Option<AuthState> {
    let text = std::fs::read_to_string(path).ok()?;
    let file: SessionFile = serde_json::from_str(&text).ok()?;
    let remaining = file
        .expires_at_unix
        .and_then(|unix| unix.checked_sub(now_unix_secs()))
        .and_then(|secs| {
            std::time::Instant::now().checked_add(std::time::Duration::from_secs(secs))
        });
    Some(AuthState {
        email: Some(file.email),
        access_token: Some(file.access_token),
        refresh_token: Some(file.refresh_token),
        expires_at: remaining,
    })
}

fn now_unix_secs() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// 从 Supabase/GoTrue 错误响应体中提取用户可读错误信息。
fn extract_auth_error(body: &str) -> String {
    if let Ok(value) = serde_json::from_str::<Value>(body) {
        if let Some(msg) = value.get("msg").and_then(Value::as_str) {
            return msg.to_string();
        }
        if let Some(msg) = value.get("error_description").and_then(Value::as_str) {
            return msg.to_string();
        }
        if let Some(msg) = value.get("error").and_then(Value::as_str) {
            return msg.to_string();
        }
        if let Some(msg) = value.get("message").and_then(Value::as_str) {
            return msg.to_string();
        }
    }
    "登录失败，请检查账号和密码".to_string()
}

/// 全局客户端单例（供 excel.rs 等写路径无侵入调用）。
static GLOBAL: Mutex<Option<SupabaseClient>> = Mutex::new(None);

/// 初始化全局客户端（应用启动时调用一次）。
pub fn init_global(client: SupabaseClient) {
    *GLOBAL.lock().unwrap() = Some(client);
}

/// 更新全局客户端配置（配置变更时调用）。
pub fn update_global_config(config: SupabaseConfig) {
    if let Some(c) = GLOBAL.lock().unwrap().as_ref() {
        c.update_config(config);
    }
}

pub fn global() -> Option<SupabaseClient> {
    GLOBAL.lock().unwrap().clone()
}

/// 后台异步推送云端变更（本地写不再被网络阻塞）。
/// 变更先同步写入本地 outbox（持久化、快速），再唤醒全局唯一的后台排水线程
/// 按 FIFO 顺序逐条推送到云端（成功即从 outbox 删除，失败保留走既有退避/熔断重试）：
/// - 顺序保证：入队在调用返回前完成，且全进程只有一个线程串行消费，
///   同一条记录的先后写操作不会乱序到达云端（旧实现每次起独立线程，
///   可能旧值覆盖新值、删除后被插入复活）；
/// - 不丢数据：应用在推送完成前退出时变更仍在 outbox 中，下次启动自动补推
///   （旧实现在线程运行中退出会静默丢失）。
pub fn push_change_async(
    file_path: String,
    sheet_name: String,
    operation: String,
    row: HashMap<String, String>,
    id: String,
) {
    // 未初始化客户端 / 未配置云端时直接跳过（与旧行为一致：无云端可推，
    // 入队只会空转），也避免后台排水线程占用数据库句柄影响临时库清理。
    match global() {
        Some(client) if client.is_configured() => {}
        _ => return,
    }
    match crate::db::connect(&file_path) {
        Ok(conn) => {
            // 入队失败（磁盘满/库锁死等）时降级为同步直推：本地已写成功，若也不推
            // 该变更将哪都不在（静默丢失）。直推失败仅能记日志，属最后防线。
            if let Err(e) = crate::outbox::enqueue(&conn, &sheet_name, &operation, &row, &id, "") {
                eprintln!("{}；降级为直接推送", e);
                if let Err(e) = push_change(&sheet_name, &operation, &row, &id) {
                    eprintln!(
                        "Supabase 推送{}失败(「{}」)：该变更既未入队也未上云，请手动重新操作该记录: {}",
                        operation, sheet_name, e
                    );
                }
            }
        }
        Err(e) => {
            // 本地数据库不可用时退化为直接推送（尽力而为，与旧行为一致）。
            eprintln!("Supabase 推送{}入队失败(「{}」): {}", operation, sheet_name, e);
            if let Err(e) = push_change(&sheet_name, &operation, &row, &id) {
                eprintln!("Supabase 推送{}失败(「{}」): {}", operation, sheet_name, e);
            }
            return;
        }
    }
    crate::outbox::wake_drain(&file_path);
}

/// 写本地成功后推送变更到云端（尽力推送；云端不可用时返回 Err，调用方可忽略或记 outbox）。
pub fn push_change(
    sheet_name: &str,
    operation: &str,
    row: &HashMap<String, String>,
    id: &str,
) -> Result<(), String> {
    let Some(client) = global() else {
        return Ok(());
    };
    if !client.cfg().is_configured() {
        return Ok(());
    }
    match operation {
        // 新增用纯 INSERT：云端主键冲突返回 409 报错，不覆盖已有数据。
        "add" => client.push_insert(sheet_name, row),
        // 编辑按主键合并覆盖（last-write-wins）。
        "update" => client.push_row(sheet_name, row),
        "delete" => client.delete_row(sheet_name, id),
        _ => Ok(()),
    }
}

/// 附件同步：上传二进制到 Storage + 推送元数据到 attachments_meta。
/// 返回 Err 表示云端不可用（本地已保存，待恢复补传）。
pub fn sync_attachment(
    meta: &crate::attachments::ScrewAttachment,
    bytes: &[u8],
) -> Result<(), String> {
    let Some(client) = global() else {
        return Ok(());
    };
    if !client.cfg().is_configured() {
        return Ok(());
    }
    client.upload_attachment(&meta.screw_spec_id, &meta.id, bytes)?;
    client.push_attachment_meta(meta)
}

/// 附件元数据变更同步（重命名/标注/排序时，不重传二进制）。
pub fn push_meta_change(meta: &crate::attachments::ScrewAttachment) -> Result<(), String> {
    let Some(client) = global() else {
        return Ok(());
    };
    if !client.cfg().is_configured() {
        return Ok(());
    }
    client.push_attachment_meta(meta)
}

/// 附件删除同步：删除 Storage 对象 + 元数据。
pub fn remove_attachment(
    screw_spec_id: &str,
    attachment_id: &str,
) -> Result<(), String> {
    let Some(client) = global() else {
        return Ok(());
    };
    if !client.cfg().is_configured() {
        return Ok(());
    }
    client.delete_attachment(screw_spec_id, attachment_id)?;
    client.delete_attachment_meta(attachment_id)
}

/// 中文表名 -> 英文表名（与 supabase/schema.sql 一致）
pub fn table_name_en(sheet_name: &str) -> Option<&'static str> {
    Some(match sheet_name {
        "螺丝规格表" => "screw_spec",
        "冲头信息表" => "punch_info",
        "冲头入库记录" => "punch_in",
        "冲头领用记录" => "punch_out",
        "冲头-螺丝规格关联" => "punch_screw_rel",
        "冲头库存汇总" => "punch_stock",
        "牙板信息表" => "die_info",
        "牙板入库记录" => "die_in",
        "牙板领用记录" => "die_out",
        "牙板-螺丝规格关联" => "die_screw_rel",
        "牙板库存汇总" => "die_stock",
        "皮带信息表" => "belt_info",
        "皮带入库记录" => "belt_in",
        "皮带使用记录" => "belt_usage",
        "皮带库存汇总" => "belt_stock",
        "主模具信息表" => "main_mold_info",
        "主模具入库记录" => "main_mold_in",
        "主模具使用记录" => "main_mold_usage",
        "主模具-线材关联" => "main_mold_wire_rel",
        "主模具库存汇总" => "main_mold_stock",
        "剪刀信息表" => "scissor_info",
        "剪刀入库记录" => "scissor_in",
        "剪刀使用记录" => "scissor_usage",
        "剪刀-线材关联" => "scissor_wire_rel",
        "剪刀库存汇总" => "scissor_stock",
        "上冲信息表" => "upper_punch_info",
        "上冲入库记录" => "upper_punch_in",
        "上冲使用记录" => "upper_punch_usage",
        "上冲-线材关联" => "upper_punch_wire_rel",
        "上冲库存汇总" => "upper_punch_stock",
        _ => return None,
    })
}

/// 中文表名 -> (云端序列名, ID 前缀)。与移动端 kPunchSeqByTable、schema.sql 一致。
/// 序列名用于调用云端 next_id RPC（自愈：分配前对齐业务表最大 id）。
fn sheet_seq(sheet_name: &str) -> Option<(&'static str, &'static str)> {
    Some(match sheet_name {
        "螺丝规格表" => ("screw_spec", "LS"),
        "冲头信息表" => ("punch", "CT"),
        "冲头入库记录" => ("punch_in", "CG"),
        "冲头领用记录" => ("punch_out", "CL"),
        "冲头-螺丝规格关联" => ("punch_screw_rel", "GL"),
        "牙板信息表" => ("die", "YB"),
        "牙板入库记录" => ("die_in", "YG"),
        "牙板领用记录" => ("die_out", "YL"),
        "牙板-螺丝规格关联" => ("die_screw_rel", "YL"),
        "皮带信息表" => ("belt", "PD"),
        "皮带入库记录" => ("belt_in", "PG"),
        "皮带使用记录" => ("belt_usage", "PS"),
        "主模具信息表" => ("main_mold", "ZM"),
        "主模具入库记录" => ("main_mold_in", "ZG"),
        "主模具使用记录" => ("main_mold_usage", "ZS"),
        "主模具-线材关联" => ("main_mold_wire_rel", "ZL"),
        "剪刀信息表" => ("scissor", "JD"),
        "剪刀入库记录" => ("scissor_in", "JG"),
        "剪刀使用记录" => ("scissor_usage", "JS"),
        "剪刀-线材关联" => ("scissor_wire_rel", "JL"),
        "上冲信息表" => ("upper_punch", "SC"),
        "上冲入库记录" => ("upper_punch_in", "SG"),
        "上冲使用记录" => ("upper_punch_usage", "SS"),
        "上冲-线材关联" => ("upper_punch_wire_rel", "SL"),
        _ => return None,
    })
}

/// Supabase 配置（保存在 config，密钥存 keyring/开发用 .dev）。
#[derive(Clone, Debug, Default, PartialEq, Deserialize, Serialize)]
pub struct SupabaseConfig {
    pub url: String,
    /// API Key：内部版本为 publishable key（配合下方 Auth 账号走 authenticated 角色），
    /// 兼容旧的 service key 直连（旁路 RLS，仅开源自行部署场景）。
    pub service_key: String,
    /// 可选 Supabase Auth 固定账号（编译期注入）。设置后自动登录并携带 JWT，
    /// 受 RLS 策略约束。不序列化：凭据只存在于内存，不写入 config.json。
    #[serde(skip_serializing, default)]
    pub auth_email: String,
    #[serde(skip_serializing, default)]
    pub auth_password: String,
}

impl SupabaseConfig {
    pub fn is_configured(&self) -> bool {
        !self.url.is_empty() && !self.service_key.is_empty()
    }
}

/// 编译期内置的 Supabase 配置（build.rs 从环境变量注入，不提交 GitHub）。
/// 用于内部版本开箱即用：用户未在设置页填写时自动启用内置配置。
/// 仅提供 URL 与 publishable key；**不再内置 Auth 固定账号**——
/// 登录必须由用户通过登录页输入员工账号（username@mold.local），
/// 未登录时只能使用本地数据，云端同步自动跳过。
pub fn builtin_default_config() -> SupabaseConfig {
    // 仅用 publishable key（配合登录后 JWT 走 authenticated 角色，受 RLS 约束）。
    // 安全：不再回退/读取 SUPABASE_SECRET_KEY（service_role），该 key 若编入二进制，
    // 拿到安装包即可提取并绕过 RLS 完全操作云端数据库。
    let api_key = option_env!("SUPABASE_PUBLISHABLE_KEY")
        .filter(|k| !k.trim().is_empty())
        .unwrap_or_default()
        .trim()
        .to_string();
    SupabaseConfig {
        url: option_env!("SUPABASE_URL").unwrap_or_default().trim().to_string(),
        service_key: api_key,
        auth_email: String::new(),
        auth_password: String::new(),
    }
}

/// Supabase REST 客户端。
#[derive(Clone)]
pub struct SupabaseClient {
    inner: std::sync::Arc<Inner>,
}

struct Inner {
    config: Mutex<SupabaseConfig>,
    auth: Mutex<AuthState>,
    /// 刷新串行锁：同一时刻只允许一个线程执行 refresh_token grant，
    /// 避免 refresh token 轮换时两线程并发用同一旧 token 刷新，输的一方
    /// 误判会话失效而清掉赢的一方刚拿到的新会话。
    /// 不复用 auth 锁：刷新含网络请求（最长 8s），持 auth 锁等待会把
    /// session()/is_logged_in() 等轻量查询一起卡死（曾导致界面长时间无响应）。
    refresh_lock: Mutex<()>,
    /// 常规数据请求客户端：连接 5s、总 8s 超时（弱网/半挂起时快速失败，避免长时间卡 UI）。
    client: reqwest::blocking::Client,
    /// 快速 RPC 客户端（next_id 等单点短请求）：连接 2s、总 3s 超时，新建取号不卡圈。
    quick: reqwest::blocking::Client,
    /// 登录会话持久化文件路径（无则仅会话内登录，重启后需重新登录）。
    session_path: Option<PathBuf>,
}

/// Supabase Auth 登录态（password grant 获取，过期前主动刷新）。
#[derive(Default)]
struct AuthState {
    /// 登录员工邮箱（username@mold.local）。
    email: Option<String>,
    access_token: Option<String>,
    refresh_token: Option<String>,
    expires_at: Option<std::time::Instant>,
}

/// refresh_token grant 的结果分类：只有「确定失效」才允许清除会话，
/// 瞬时故障（网络/5xx）必须保留会话等待重试，避免弱网时误登出。
enum RefreshOutcome {
    /// 刷新成功，携带新令牌。
    Refreshed(AuthState),
    /// 明确失效（HTTP 400/401：refresh_token 被吊销/轮换/非法），可安全清除会话。
    Invalid(String),
    /// 瞬时故障（网络不通/超时/解析失败/5xx 等），保留会话稍后重试。
    Transient(String),
}

/// 无 `id` 列的整表同步表（schema 主键为各自 camelCase 列名，如 punch_stock."punchId"）：
/// 不能按 id 排序/对账（PostgREST 42703 column does not exist），
/// 恒全量按主键列分页拉取，本地依赖主键唯一索引去重（与 mobile-web sync.ts 同口径，勿改单边）。
pub(crate) fn idless_pk_col(table_en: &str) -> Option<&'static str> {
    match table_en {
        "punch_stock" => Some("punchId"),
        "die_stock" => Some("dieId"),
        "belt_stock" => Some("beltId"),
        "main_mold_stock" => Some("mainMoldId"),
        "scissor_stock" => Some("scissorId"),
        "upper_punch_stock" => Some("upperPunchId"),
        _ => None,
    }
}

/// 该业务表（中文名）是否为无 id 列的整表同步表（sync_from_cloud 跳过水位与 id 对账用）。
pub fn is_idless_sheet(sheet_name: &str) -> bool {
    table_name_en(sheet_name).and_then(idless_pk_col).is_some()
}

impl SupabaseClient {
    /// 创建客户端；`session_path` 非空时尝试恢复上次登录会话（重启免登录）。
    pub fn new(config: SupabaseConfig, session_path: Option<PathBuf>) -> Self {
        let auth = session_path
            .as_deref()
            .and_then(load_session)
            .unwrap_or_default();
        Self {
            inner: std::sync::Arc::new(Inner {
                config: Mutex::new(config),
                auth: Mutex::new(auth),
                refresh_lock: Mutex::new(()),
                client: reqwest::blocking::Client::builder()
                    // 连接阶段单独超时：本机若因多虚拟网卡/TLS 挂起，5s 即失败。
                    .connect_timeout(std::time::Duration::from_secs(5))
                    // 总超时 8s：单次云端请求（拉表/推送）最多 8s 失败，
                    // 云端不可达时整体同步快速收敛，不再出现长时间转圈。
                    .timeout(std::time::Duration::from_secs(8))
                    .build()
                    .unwrap_or_default(),
                quick: reqwest::blocking::Client::builder()
                    .connect_timeout(std::time::Duration::from_secs(2))
                    .timeout(std::time::Duration::from_secs(3))
                    .build()
                    .unwrap_or_default(),
                session_path,
            }),
        }
    }

    /// 更新配置（配置变更后调用）。
    pub fn update_config(&self, config: SupabaseConfig) {
        *self.inner.config.lock().unwrap() = config;
    }

    /// 当前是否已配置可用（url 与密钥均非空）。
    pub fn is_configured(&self) -> bool {
        self.cfg().is_configured()
    }

    fn cfg(&self) -> SupabaseConfig {
        self.inner.config.lock().unwrap().clone()
    }

    fn endpoint(&self, table_en: &str) -> String {
        let cfg = self.cfg();
        format!("{}/rest/v1/{}", cfg.url.trim_end_matches('/'), table_en)
    }

    fn headers(&self) -> reqwest::header::HeaderMap {
        use reqwest::header::{HeaderMap, HeaderValue, AUTHORIZATION, CONTENT_TYPE};
        let cfg = self.cfg();
        let api_key = cfg.service_key.trim();
        // 配置了 Auth 账号时用登录 JWT（authenticated 角色，受 RLS 约束）；
        // 否则直接以 API Key 作为 Bearer（旧 service key / 自部署模式）。
        let bearer = self.auth_bearer().unwrap_or_else(|| api_key.to_string());
        let mut h = HeaderMap::new();
        if let (Ok(k), Ok(auth)) = (
            HeaderValue::from_str(api_key),
            HeaderValue::from_str(&format!("Bearer {}", bearer)),
        ) {
            h.insert("apikey", k.clone());
            h.insert(AUTHORIZATION, auth);
        }
        h.insert(CONTENT_TYPE, HeaderValue::from_static("application/json"));
        h
    }

    /// 取有效的登录 JWT：缓存未过期直接用；临近过期先 refresh_token。
    /// **不再使用编译期内置固定账号自动登录**：无有效会话（未登录）返回 None，
    /// 调用方回退 API Key（publishable）直连，RLS 会拒绝业务数据访问，
    /// 从而保证"未登录只能用本地数据"。
    /// 重要：不能在持有 auth 锁时调用 auth_grant_refresh（网络请求最长 8s，
    /// 持锁等待会把 session()/logout() 等一起卡死）。并发刷新改用独立的
    /// refresh_lock 串行化：拿到刷新锁后先复查令牌是否已被其他线程刷新
    /// （双检查），避免用已轮换的旧 refresh_token 重复请求；
    /// 网络请求期间不持任何锁，轻量查询不受影响。
    fn auth_bearer(&self) -> Option<String> {
        let (access, expiry, refresh, email) = {
            let guard = self.inner.auth.lock().unwrap();
            if guard.access_token.is_none() {
                return None;
            }
            (
                guard.access_token.clone(),
                guard.expires_at,
                guard.refresh_token.clone(),
                guard.email.clone(),
            )
        };
        if let Some(expiry) = expiry {
            if std::time::Instant::now() + std::time::Duration::from_secs(120) < expiry {
                return access;
            }
        }
        // 无 refresh_token 无法续期：返回 None（调用方回退 API Key），
        // 但**不清除会话**——token 可能仍被云端接受，401 时由 ok() 统一处理登出。
        let refresh_token = refresh?;
        // 串行化刷新 + 双检查：等锁期间其他线程可能已完成刷新，先复查再发请求，
        // 防止两个线程都用同一旧 refresh_token 刷新（轮换后输的一方会误判会话失效）。
        let _refresh_guard = self.inner.refresh_lock.lock().unwrap_or_else(|p| p.into_inner());
        {
            let guard = self.inner.auth.lock().unwrap();
            if guard.access_token.is_none() {
                // 等锁期间已被登出/清空，尊重最新状态。
                return None;
            }
            if let Some(expiry) = guard.expires_at {
                if std::time::Instant::now() + std::time::Duration::from_secs(120) < expiry {
                    return guard.access_token.clone();
                }
            }
        }
        match self.auth_grant_refresh(email.as_deref(), &refresh_token) {
            RefreshOutcome::Refreshed(state) => {
                let token = state.access_token.clone();
                let fresh_email = state.email.clone().or(email);
                *self.inner.auth.lock().unwrap() = state;
                // 持久化新令牌（refresh_token 已轮换，不保存则下次启动恢复旧值必然失效，
                // 造成反复重新登录）。
                if let Some(fresh_email) = fresh_email {
                    self.save_session(&fresh_email);
                }
                return token;
            }
            RefreshOutcome::Invalid(err) => {
                // 明确失效（400/401：refresh_token 被吊销/轮换/格式非法）。
                // 清除内存与持久化会话，让界面正确显示「未登录」并引导重新登录，
                // 避免带着过期 token 反复请求（RLS 401）导致「同步不了」。
                eprintln!("[Supabase] 登录会话已失效（{}），清除登录态", err);
                *self.inner.auth.lock().unwrap() = AuthState::default();
                self.clear_session();
                None
            }
            RefreshOutcome::Transient(err) => {
                // 瞬时故障（网络不通/超时/5xx）：会话可能仍有效，**不清除**，
                // 返回 None 让本次请求回退 API Key（RLS 拒绝视为云端暂不可用），
                // 待网络恢复后下次请求再重试刷新。避免弱网时把用户误登出。
                eprintln!("[Supabase] 刷新登录态暂时失败（{}），保留会话稍后重试", err);
                None
            }
        }
    }

    /// GoTrue token endpoint：员工账号登录（password grant）。失败返回可读错误信息。
    fn auth_grant_password(&self, email: &str, password: &str) -> Result<AuthState, String> {
        let cfg = self.cfg();
        let url = format!(
            "{}/auth/v1/token?grant_type=password",
            cfg.url.trim_end_matches('/')
        );
        let body = json!({ "email": email, "password": password });
        let resp = self
            .inner
            .client
            .post(url)
            .header("apikey", cfg.service_key.trim())
            .header(reqwest::header::CONTENT_TYPE, "application/json")
            .body(body.to_string())
            .send()
            .map_err(|e| format!("无法连接云端认证服务: {}", e))?;
        if !resp.status().is_success() {
            eprintln!("[Supabase] 登录失败: HTTP {}", resp.status());
            let body_text = resp.text().unwrap_or_default();
            return Err(extract_auth_error(&body_text));
        }
        let value: Value = serde_json::from_str(&resp.text().map_err(|e| e.to_string())?)
            .map_err(|e| format!("解析登录响应失败: {}", e))?;
        let expires_in = value.get("expires_in").and_then(Value::as_u64).unwrap_or(3600);
        Ok(AuthState {
            email: Some(email.to_string()),
            access_token: value.get("access_token").and_then(Value::as_str).map(String::from),
            refresh_token: value.get("refresh_token").and_then(Value::as_str).map(String::from),
            expires_at: std::time::Instant::now()
                .checked_add(std::time::Duration::from_secs(expires_in)),
        })
    }

    /// GoTrue token endpoint：refresh_token grant（刷新过期 JWT，保留原登录账号）。
    /// 不再内部读取 auth 状态（email 由调用方传入），避免与 auth 锁交互。
    fn auth_grant_refresh(&self, email: Option<&str>, refresh_token: &str) -> RefreshOutcome {
        let cfg = self.cfg();
        let url = format!(
            "{}/auth/v1/token?grant_type=refresh_token",
            cfg.url.trim_end_matches('/')
        );
        let body = json!({ "refresh_token": refresh_token });
        let resp = match self
            .inner
            .client
            .post(url)
            .header("apikey", cfg.service_key.trim())
            .header(reqwest::header::CONTENT_TYPE, "application/json")
            .body(body.to_string())
            .send()
        {
            Ok(resp) => resp,
            Err(e) => return RefreshOutcome::Transient(format!("网络错误: {}", e)),
        };
        let status = resp.status();
        if !status.is_success() {
            let body_text = resp.text().unwrap_or_default();
            // 400/401：refresh_token 已被吊销/轮换或非法——会话确定失效；
            // 其余（5xx/429 等）：服务端瞬时问题，会话可能仍有效，不清除。
            if status == reqwest::StatusCode::BAD_REQUEST
                || status == reqwest::StatusCode::UNAUTHORIZED
            {
                eprintln!(
                    "[Supabase] 刷新登录态失败(会话失效): HTTP {} {}",
                    status, body_text
                );
                return RefreshOutcome::Invalid(extract_auth_error(&body_text));
            }
            eprintln!("[Supabase] 刷新登录态失败(瞬时): HTTP {}", status);
            return RefreshOutcome::Transient(format!("HTTP {}", status));
        }
        let value: Value = match serde_json::from_str(&resp.text().unwrap_or_default()) {
            Ok(value) => value,
            Err(e) => return RefreshOutcome::Transient(format!("解析刷新响应失败: {}", e)),
        };
        let expires_in = value.get("expires_in").and_then(Value::as_u64).unwrap_or(3600);
        RefreshOutcome::Refreshed(AuthState {
            email: email.map(String::from),
            access_token: value.get("access_token").and_then(Value::as_str).map(String::from),
            refresh_token: value.get("refresh_token").and_then(Value::as_str).map(String::from),
            expires_at: std::time::Instant::now()
                .checked_add(std::time::Duration::from_secs(expires_in)),
        })
    }

    /// 员工账号登录：username 映射为 username@mold.local，走 Supabase Auth password grant。
    /// 成功后保存登录态并持久化（重启后自动恢复），返回登录邮箱。
    pub fn login(&self, username: &str, password: &str) -> Result<Value, String> {
        let username = username.trim();
        if username.is_empty() || password.is_empty() {
            return Err("请输入账号和密码".to_string());
        }
        let email = format!("{}@mold.local", username);
        let state = self.auth_grant_password(&email, password)?;
        if state.access_token.is_none() {
            return Err("登录成功但未获得访问令牌，请重试".to_string());
        }
        let email_saved = state.email.clone().unwrap_or(email);
        *self.inner.auth.lock().unwrap() = state;
        self.save_session(&email_saved);
        Ok(json!({ "success": true, "email": email_saved }))
    }

    /// 当前登录会话状态（供前端判断是否需要登录）。
    pub fn session(&self) -> Value {
        let guard = self.inner.auth.lock().unwrap();
        json!({
            "logged_in": guard.access_token.is_some(),
            "email": guard.email.clone(),
        })
    }

    /// 是否已登录（有 access_token 即视为已登录；过期时 auth_bearer 会自动刷新）。
    pub fn is_logged_in(&self) -> bool {
        self.inner.auth.lock().unwrap().access_token.is_some()
    }

    /// 退出登录：清空内存登录态并删除持久化会话文件。
    pub fn logout(&self) {
        *self.inner.auth.lock().unwrap() = AuthState::default();
        self.clear_session();
    }

    /// 响应检查：401 时丢弃缓存的登录令牌并删除持久化会话（令牌被吊销/过期时自愈），
    /// 下次请求回到未登录态，界面提示重新登录。
    fn ok(&self, resp: &reqwest::blocking::Response) -> bool {
        if resp.status() == reqwest::StatusCode::UNAUTHORIZED {
            eprintln!("[Supabase] 云端返回 401，清除登录态");
            *self.inner.auth.lock().unwrap() = AuthState::default();
            self.clear_session();
        }
        resp.status().is_success()
    }

    /// 持久化当前登录会话到配置目录（重启后恢复，免重复登录）。
    fn save_session(&self, email: &str) {
        let Some(path) = &self.inner.session_path else {
            return;
        };
        let guard = self.inner.auth.lock().unwrap();
        let file = SessionFile {
            email: email.to_string(),
            access_token: guard.access_token.clone().unwrap_or_default(),
            refresh_token: guard.refresh_token.clone().unwrap_or_default(),
            expires_at_unix: guard.expires_at.and_then(|instant| {
                let remaining = instant.checked_duration_since(std::time::Instant::now());
                remaining.map(|d| now_unix_secs() + d.as_secs())
            }),
        };
        if let Some(parent) = path.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        if let Ok(text) = serde_json::to_string_pretty(&file) {
            let _ = std::fs::write(path, text);
        }
    }

    /// 删除持久化会话文件（退出登录）。
    fn clear_session(&self) {
        if let Some(path) = &self.inner.session_path {
            let _ = std::fs::remove_file(path);
        }
    }

    /// 推送单条 upsert（按主键合并，last-write-wins 由 updated_at 保证）。
    /// 返回 Err 表示推送失败（云端不可用等），调用方可将变更留在 outbox 待重试。
    pub fn push_row(
        &self,
        sheet_name: &str,
        row: &HashMap<String, String>,
    ) -> Result<(), String> {
        let Some(table_en) = table_name_en(sheet_name) else {
            return Ok(()); // 非业务表不推送
        };
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(());
        }
        let mut obj = serde_json::Map::new();
        for (k, v) in row {
            obj.insert(k.clone(), serde_json::Value::String(v.clone()));
        }
        let body = json!([obj]);
        let resp = self
            .inner
            .client
            .post(self.endpoint(table_en))
            .headers(self.headers())
            .header("Prefer", "resolution=merge-duplicates,return=minimal")
            .body(body.to_string())
            .send()
            .map_err(|e| format!("推送「{}」失败: {}", sheet_name, e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("推送「{}」失败: HTTP {} {}", sheet_name, status, text));
        }
        Ok(())
    }

    /// 云端纯新增单条（不带 merge-duplicates）：主键 id 冲突时 PostgREST 返回
    /// 409 报错，而不是覆盖已有记录——防止「新建分配到已存在旧号覆盖数据」。
    pub fn push_insert(
        &self,
        sheet_name: &str,
        row: &HashMap<String, String>,
    ) -> Result<(), String> {
        let Some(table_en) = table_name_en(sheet_name) else {
            return Ok(()); // 非业务表不推送
        };
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(());
        }
        let mut obj = serde_json::Map::new();
        for (k, v) in row {
            obj.insert(k.clone(), serde_json::Value::String(v.clone()));
        }
        let body = json!([obj]);
        let resp = self
            .inner
            .client
            .post(self.endpoint(table_en))
            .headers(self.headers())
            .body(body.to_string())
            .send()
            .map_err(|e| format!("新增推送「{}」失败: {}", sheet_name, e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("新增「{}」云端冲突或失败: HTTP {} {}", sheet_name, status, text));
        }
        Ok(())
    }

    /// 向云端表批量插入 JSON 数组（用于操作日志等非业务表）。
    pub fn insert_json(&self, table_en: &str, rows: &Value) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(());
        }
        let resp = self
            .inner
            .client
            .post(self.endpoint(table_en))
            .headers(self.headers())
            .body(rows.to_string())
            .send()
            .map_err(|e| format!("插入「{}」失败: {}", table_en, e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!(
                "插入「{}」云端失败: HTTP {} {}",
                table_en, status, text
            ));
        }
        Ok(())
    }

    /// 从云端查询 operation_log（按 ts 倒序，分页）。
    /// 返回 [{id, ts, tableName, operation, recordId, summary, user, platform, device}]
    pub fn select_operation_logs(
        &self,
        limit: i64,
        offset: i64,
    ) -> Result<Value, String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        let url = format!(
            "{}?select=*&order=ts.desc&limit={}&offset={}",
            self.endpoint("operation_log"),
            limit,
            offset
        );
        let resp = self
            .inner
            .client
            .get(url)
            .headers(self.headers())
            .send()
            .map_err(|e| format!("查询操作日志失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("查询操作日志失败: HTTP {} {}", status, text));
        }
        resp.json::<Value>()
            .map_err(|e| format!("解析操作日志失败: {}", e))
    }

    /// 清空云端 operation_log（桌面端清空操作，服务端角色执行）。
    pub fn clear_operation_logs(&self) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(());
        }
        let url = format!("{}?ts=gte.0", self.endpoint("operation_log"));
        let resp = self
            .inner
            .client
            .delete(url)
            .headers(self.headers())
            .send()
            .map_err(|e| format!("清空操作日志失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("清空操作日志失败: HTTP {} {}", status, text));
        }
        Ok(())
    }

    /// 云端删除单条记录 —— **软删除（标记废弃）**，绝不物理删除。
    ///
    /// 为什么必须软删：物理删除会让「云端已删除」与「本地从未拉到」在拉取结果里完全同形，
    /// 各端只能靠「本地有该 id、云端 id 集合里没有」反推删除 —— 一旦云端 id 列表不完整
    /// （分页中断 / RLS 静默过滤 / 表名映射异常），就会把大量真实数据当孤儿误删且不可逆。
    /// 软删后已废弃的行仍留在云端（id 恒在集合内），差异变得可判定：
    /// deleted_at 非空 = 明确删除信号；id 不在云端 = 只可能是本地新增，绝不是删除。
    ///
    /// 兼容：云端表尚未执行软删迁移（无 deleted_at 列，报 42703 / PGRST204）时
    /// 自动回退物理删除并告警，保证迁移顺序不敏感、老云端仍可删除。
    pub fn delete_row(&self, sheet_name: &str, id: &str) -> Result<(), String> {
        let Some(table_en) = table_name_en(sheet_name) else {
            return Ok(());
        };
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(());
        }
        let filter = format!("id=eq.\"{}\"", id.replace('"', "\"\""));
        let url = format!("{}?{}", self.endpoint(table_en), filter);
        let body = json!({
            "deleted_at": chrono::Utc::now().to_rfc3339(),
            "deleted_by": "desktop",
        });
        let resp = self
            .inner
            .client
            .patch(&url)
            .headers(self.headers())
            .header("Prefer", "return=minimal")
            .body(body.to_string())
            .send()
            .map_err(|e| format!("删除「{}」云端记录失败: {}", sheet_name, e))?;
        if self.ok(&resp) {
            return Ok(());
        }
        let status = resp.status();
        let text = resp.text().unwrap_or_default();
        // 云端未执行软删迁移（列不存在）→ 回退物理删除，并在日志里明确提示跑迁移。
        if text.contains("42703") || text.contains("PGRST204") || text.contains("deleted_at") {
            eprintln!(
                "「{}」云端无 deleted_at 列（未执行软删迁移 migrate_2026-09-15_soft_delete.sql），本次回退物理删除：{}",
                sheet_name, id
            );
            return self.hard_delete_row(sheet_name, table_en, &filter);
        }
        Err(format!(
            "删除「{}」云端记录失败: HTTP {} {}",
            sheet_name, status, text
        ))
    }

    /// 物理删除单个 id 行：仅用于「云端尚未执行软删迁移」的兜底路径。
    /// 正常业务路径一律走 [`Self::delete_row`]（软删），除非人工执行了迁移脚本。
    fn hard_delete_row(&self, sheet_name: &str, table_en: &str, filter: &str) -> Result<(), String> {
        let url = format!("{}?{}", self.endpoint(table_en), filter);
        let resp = self
            .inner
            .client
            .delete(url)
            .headers(self.headers())
            .send()
            .map_err(|e| format!("删除「{}」云端记录失败: {}", sheet_name, e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!(
                "删除「{}」云端记录失败: HTTP {} {}",
                sheet_name, status, text
            ));
        }
        Ok(())
    }

    /// 统计云端某表的**有效行数**（`deleted_at is null`），供各端校验本地是否缺行。
    ///
    /// 用途：增量水位只前进不回退，一旦水位被推进，本地缺失的历史行再也不会被拉到
    /// （真实事故：同步成功 100+ 条，本地只剩最近变动的几行）。同步时用本函数取云端
    /// 有效行数，与本地有效行数比较 —— 本地少于云端即判定「本地落后」，强制全量补齐该表。
    ///
    /// 返回 `Ok(None)` 表示无法确定（表未映射 / 未配置 / 请求失败），调用方跳过校验，
    /// 不阻断同步。用 HEAD + `Prefer: count=exact` 只取计数，不传数据。
    pub fn count_table(&self, sheet_name: &str) -> Result<Option<u64>, String> {
        let Some(table_en) = table_name_en(sheet_name) else {
            return Ok(None);
        };
        if !self.cfg().is_configured() {
            return Ok(None);
        }
        // 先按「有效行」过滤；云端尚未执行软删迁移（无列，42703）时回退为全表计数。
        match self.count_table_filtered(table_en, true) {
            Ok(count) => Ok(Some(count)),
            Err(_) => self.count_table_filtered(table_en, false).map(Some),
        }
    }

    /// 计数底层实现：`live_only` 时附加 `deleted_at=is.null` 过滤。
    fn count_table_filtered(&self, table_en: &str, live_only: bool) -> Result<u64, String> {
        let mut url = self.endpoint(table_en);
        url.push_str("?select=");
        // 无 id 表用各自主键列（select=id 会 42703）；只取一列，计数由响应头给出。
        url.push_str(idless_pk_col(table_en).unwrap_or("id"));
        if live_only {
            url.push_str("&deleted_at=is.null");
        }
        let resp = self
            .inner
            .client
            .head(url)
            .headers(self.headers())
            .header("Prefer", "count=exact")
            .header("Range", "0-0")
            .send()
            .map_err(|e| format!("统计「{}」云端行数失败: {}", table_en, e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!(
                "统计「{}」云端行数失败: HTTP {} {}",
                table_en, status, text
            ));
        }
        // PostgREST 用 Content-Range 回传总数：`0-0/123`（空表为 `*/0`）。
        let raw = resp
            .headers()
            .get("content-range")
            .and_then(|v| v.to_str().ok())
            .unwrap_or("")
            .to_string();
        let total = raw
            .rsplit('/')
            .next()
            .and_then(|s| s.trim().parse::<u64>().ok())
            .ok_or_else(|| format!("统计「{}」云端行数失败: 无法解析 Content-Range「{}」", table_en, raw))?;
        Ok(total)
    }

    /// 从云端增量拉取某表数据（默认全部；可传 updated_after）。
    /// 返回 (表格英文名, 行列表)，行内键为 camelCase 列名。
    /// 分页拉取（每页 1000 行，带稳定排序）：PostgREST 单请求默认截断 1000 行，
    /// 截断结果整表写入/推进水位会永久漏数据。增量用 gte：与水位同时间戳的行重复
    /// 拉取由本地 upsert 幂等吸收，保证同秒批量写入不漏。
    pub fn pull_table(
        &self,
        sheet_name: &str,
        updated_after: Option<&str>,
    ) -> Result<Vec<HashMap<String, String>>, String> {
        let Some(table_en) = table_name_en(sheet_name) else {
            return Ok(Vec::new());
        };
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(Vec::new());
        }
        const PAGE: usize = 1000;
        // 安全上限：防异常服务端翻页不收敛
        const HARD_LIMIT: usize = 200_000;
        let pk_col = idless_pk_col(table_en);
        // 无 id 表恒全量（忽略水位）：增量路径按 updated_at,id 排序会 42703
        let incremental = updated_after.is_some() && pk_col.is_none();
        let order_expr: String = if incremental {
            "updated_at.asc,id.asc".to_string()
        } else {
            format!("{}.asc", pk_col.unwrap_or("id"))
        };
        let mut out: Vec<HashMap<String, String>> = Vec::new();
        let mut offset = 0usize;
        loop {
            let mut url = self.endpoint(table_en);
            let sep = if url.contains('?') { "&" } else { "?" };
            url = format!(
                "{}{}order={}&offset={}&limit={}",
                url,
                sep,
                url_encode(&order_expr),
                offset,
                PAGE
            );
            if incremental {
                if let Some(after) = updated_after {
                    url = format!("{}&updated_at=gte.{}", url, url_encode(after));
                }
            }
            let resp = self
                .inner
                .client
                .get(url)
                .headers(self.headers())
                .send()
                .map_err(|e| format!("拉取「{}」失败: {}", sheet_name, e))?;
            if !self.ok(&resp) {
                let status = resp.status();
                let text = resp.text().unwrap_or_default();
                return Err(format!(
                    "拉取「{}」失败: HTTP {} {}",
                    sheet_name, status, text
                ));
            }
            let arr: Vec<serde_json::Value> = resp
                .json()
                .map_err(|e| format!("解析「{}」响应失败: {}", sheet_name, e))?;
            let page_len = arr.len();
            for item in arr {
                let mut map = HashMap::new();
                if let Some(obj) = item.as_object() {
                    for (k, v) in obj {
                        match v {
                            serde_json::Value::String(s) => {
                                map.insert(k.clone(), s.clone());
                            }
                            serde_json::Value::Number(n) => {
                                map.insert(k.clone(), n.to_string());
                            }
                            serde_json::Value::Bool(b) => {
                                map.insert(k.clone(), b.to_string());
                            }
                            _ => {}
                        }
                    }
                }
                // 保留 updated_at（增量同步需用它计算水位；写入本地表时会被 schema 过滤丢弃）。
                out.push(map);
            }
            if page_len < PAGE {
                break;
            }
            offset += PAGE;
        }
        Ok(out)
    }

    /// 分页拉取某表全量 id（删除对账用）。表名未知时返回 None（跳过对账）。
    pub fn pull_table_ids(&self, sheet_name: &str) -> Result<Option<Vec<String>>, String> {
        let Some(table_en) = table_name_en(sheet_name) else {
            return Ok(None);
        };
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(None);
        }
        const PAGE: usize = 1000;
        const HARD_LIMIT: usize = 200_000;
        let mut ids = Vec::new();
        let mut offset = 0usize;
        loop {
            let url = format!(
                "{}?select=id&order=id.asc&offset={}&limit={}",
                self.endpoint(table_en),
                offset,
                PAGE
            );
            let resp = self
                .inner
                .client
                .get(url)
                .headers(self.headers())
                .send()
                .map_err(|e| format!("拉取「{}」id 集合失败: {}", sheet_name, e))?;
            if !self.ok(&resp) {
                let status = resp.status();
                let text = resp.text().unwrap_or_default();
                return Err(format!(
                    "拉取「{}」id 集合失败: HTTP {} {}",
                    sheet_name, status, text
                ));
            }
            let arr: Vec<serde_json::Value> = resp
                .json()
                .map_err(|e| format!("解析「{}」id 响应失败: {}", sheet_name, e))?;
            let page_len = arr.len();
            for item in arr {
                if let Some(id) = item.get("id").and_then(|v| v.as_str()) {
                    ids.push(id.to_string());
                }
            }
            if page_len < PAGE || ids.len() >= HARD_LIMIT {
                break;
            }
            offset += PAGE;
        }
        Ok(Some(ids))
    }

    /// 读取 AI 助手指定会话的消息（按 createdAt 升序，旧→新）。
    /// 会话表 agent_chat_messages 不参与业务同步，直接用英文表名操作。
    pub fn pull_agent_messages(
        &self,
        session_id: &str,
    ) -> Result<Vec<HashMap<String, String>>, String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(Vec::new());
        }
        let url = format!(
            "{}?sessionId=eq.{}&order=createdAt.asc",
            self.endpoint("agent_chat_messages"),
            url_encode(session_id)
        );
        let resp = self
            .inner
            .client
            .get(url)
            .headers(self.headers())
            .send()
            .map_err(|e| format!("拉取 AI 会话失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("拉取 AI 会话失败: HTTP {} {}", status, text));
        }
        let arr: Vec<serde_json::Value> = resp
            .json()
            .map_err(|e| format!("解析 AI 会话响应失败: {}", e))?;
        let mut out = Vec::new();
        for item in arr {
            let mut map = HashMap::new();
            if let Some(obj) = item.as_object() {
                for (k, v) in obj {
                    match v {
                        serde_json::Value::String(s) => {
                            map.insert(k.clone(), s.clone());
                        }
                        _ => {}
                    }
                }
            }
            map.remove("updated_at");
            out.push(map);
        }
        Ok(out)
    }

    /// 追加一条 AI 会话消息（upsert，按 id 合并）。
    pub fn push_agent_message(&self, row: &HashMap<String, String>) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(());
        }
        let mut obj = serde_json::Map::new();
        for (k, v) in row {
            obj.insert(k.clone(), serde_json::Value::String(v.clone()));
        }
        let body = json!([obj]);
        let resp = self
            .inner
            .client
            .post(self.endpoint("agent_chat_messages"))
            .headers(self.headers())
            .header("Prefer", "resolution=merge-duplicates,return=minimal")
            .body(body.to_string())
            .send()
            .map_err(|e| format!("推送 AI 会话消息失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("推送 AI 会话消息失败: HTTP {} {}", status, text));
        }
        Ok(())
    }

    /// 为 AI 会话消息分配下一个 ID（调用云端 next_id RPC，CH 前缀）。
    pub fn next_id_for_agent_chat(&self) -> Result<String, String> {
        self.next_id("agent_chat", "CH")
    }

    /// 调用云端 next_id RPC 分配全局唯一 ID（跨端唯一，自愈跳过已存在号）。
    /// [seq_name] 云端序列名（如 "screw_spec"、"punch"）；[prefix] ID 前缀（如 "LS"、"CT"）。
    pub fn next_id(&self, seq_name: &str, prefix: &str) -> Result<String, String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        let url = format!("{}/rest/v1/rpc/next_id", cfg.url.trim_end_matches('/'));
        let body = json!({ "p_seq": seq_name, "p_prefix": prefix });
        // 用快速客户端（2s 连接 + 3s 总超时）：取号是单点短请求，
        // 云端不可达时 3s 内回退本地序号，新建记录不再长时间转圈。
        let resp = self
            .inner
            .quick
            .post(url)
            .headers(self.headers())
            .body(body.to_string())
            .send()
            .map_err(|e| format!("调用 next_id 失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("调用 next_id 失败: HTTP {} {}", status, text));
        }
        let text = resp.text().unwrap_or_default();
        let id = text.trim().trim_matches('"').to_string();
        if id.is_empty() {
            return Err("next_id 返回空".to_string());
        }
        Ok(id)
    }

    /// 为指定业务工作表分配云端全局唯一 ID（优先云端，失败回退本地由调用方处理）。
    /// 返回 None 表示云端不可用或未配置，调用方应回退本地序号。
    pub fn next_id_for_sheet(&self, sheet_name: &str) -> Option<String> {
        let (seq_name, prefix) = sheet_seq(sheet_name)?;
        match self.next_id(seq_name, prefix) {
            Ok(id) => Some(id),
            Err(_) => None,
        }
    }

    /// 清空 AI 助手指定会话（配合界面「清空对话」）。
    pub fn clear_agent_messages(&self, session_id: &str) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(());
        }
        let url = format!(
            "{}?sessionId=eq.{}",
            self.endpoint("agent_chat_messages"),
            url_encode(session_id)
        );
        let resp = self
            .inner
            .client
            .delete(url)
            .headers(self.headers())
            .send()
            .map_err(|e| format!("清空 AI 会话失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("清空 AI 会话失败: HTTP {} {}", status, text));
        }
        Ok(())
    }

    /// 测试连接：对 screw_spec 发起 count 查询。
    pub fn test_connection(&self) -> Result<u64, String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        let url = format!("{}?select=id", self.endpoint("screw_spec"));
        let resp = self
            .inner
            .client
            .get(url)
            .headers(self.headers())
            .header("Prefer", "count=exact")
            .send()
            .map_err(|e| format!("连接失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("连接失败: HTTP {} {}", status, text));
        }
        let count = resp
            .headers()
            .get("content-range")
            .and_then(|v| v.to_str().ok())
            .and_then(|s| s.split('/').nth(1))
            .and_then(|s| s.parse::<u64>().ok())
            .unwrap_or(0);
        Ok(count)
    }

    /// 读取包装箱标签产品模板（box_label_preset，含 QAD 编码与打印类型）。
    ///
    /// 注意：本表的时间列是 **snake_case** 的 `created_at` / `updated_at`，
    /// 与 `agent_chat_messages` 的 `"createdAt"` 不同名。曾误写 `order=createdAt.asc`，
    /// PostgREST 直接 400（column box_label_preset.createdAt does not exist），
    /// 前端又静默回退内置模板，表现为「保存云端后一刷新就没了」。
    /// 用常规客户端（总超时 8s）而非 quick（3s）：这是进页面的关键数据，
    /// 宁可多等也别静默失败退回旧模板。
    pub fn fetch_box_label_presets(&self) -> Result<Vec<Value>, String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        let url = format!(
            "{}?select=*&order=created_at.asc",
            self.endpoint("box_label_preset")
        );
        let resp = self
            .inner
            .client
            .get(url)
            .headers(self.headers())
            .send()
            .map_err(|e| format!("拉取包装箱模板失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("拉取包装箱模板失败: HTTP {} {}", status, text));
        }
        resp.json()
            .map_err(|e| format!("解析包装箱模板失败: {}", e))
    }

    /// 保存包装箱标签产品模板（按品号 upsert：云端已有该品号则更新，否则插入）。
    /// preset 为 camelCase 键的 JSON（nameSpec/repoNo/qadCode/batchNo/数量/company/printType）。
    pub fn save_box_label_preset(&self, preset: &Value) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        let repo_no = preset
            .get("repoNo")
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim()
            .to_string();
        if repo_no.is_empty() {
            return Err("品号为空，无法保存模板".to_string());
        }
        let body = json!({
            "nameSpec": preset.get("nameSpec").and_then(Value::as_str).unwrap_or(""),
            "repoNo": repo_no,
            "qadCode": preset.get("qadCode").and_then(Value::as_str).unwrap_or(""),
            "batchNo": preset.get("batchNo").and_then(Value::as_str).unwrap_or(""),
            "minPackQty": preset.get("minPackQty").and_then(Value::as_i64).unwrap_or(0),
            "innerPackQty": preset.get("innerPackQty").and_then(Value::as_i64).unwrap_or(0),
            "innerPackUnit": preset.get("innerPackUnit").and_then(Value::as_str).unwrap_or("袋"),
            "packQty": preset.get("packQty").and_then(Value::as_i64).unwrap_or(0),
            "company": preset.get("company").and_then(Value::as_str).unwrap_or(""),
            "printType": preset.get("printType").and_then(Value::as_str).unwrap_or("qrcode"),
            "updated_at": chrono::Utc::now().to_rfc3339(),
        });
        // 查该品号是否已有模板
        let find_url = format!(
            "{}?select=id&repoNo=eq.{}&limit=1",
            self.endpoint("box_label_preset"),
            url_encode(&repo_no)
        );
        let resp = self
            .inner
            .quick
            .get(find_url)
            .headers(self.headers())
            .send()
            .map_err(|e| format!("查询包装箱模板失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("查询包装箱模板失败: HTTP {} {}", status, text));
        }
        let rows: Vec<Value> = resp.json().map_err(|e| format!("解析包装箱模板失败: {}", e))?;
        let resp = if let Some(id) = rows.get(0).and_then(|r| r.get("id")).and_then(Value::as_str) {
            // 更新已有模板
            let url = format!("{}?id=eq.{}", self.endpoint("box_label_preset"), url_encode(id));
            self.inner
                .quick
                .patch(url)
                .headers(self.headers())
                .body(body.to_string())
                .send()
                .map_err(|e| format!("保存包装箱模板失败: {}", e))?
        } else {
            // 插入新模板
            self.inner
                .quick
                .post(self.endpoint("box_label_preset"))
                .headers(self.headers())
                .body(body.to_string())
                .send()
                .map_err(|e| format!("保存包装箱模板失败: {}", e))?
        };
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("保存包装箱模板失败: HTTP {} {}", status, text));
        }
        Ok(())
    }

    /// 删除包装箱标签产品模板（云端 box_label_preset，按 id 精确删除）。
    ///
    /// 用 `Prefer: return=representation` 拿回被删行：RLS 的 delete 策略不匹配时
    /// PostgREST 会静默返回 204（0 行），只看状态码会把「没删掉」误报成成功。
    pub fn delete_box_label_preset(&self, id: &str) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        let id = id.trim();
        if id.is_empty() {
            return Err("模板 id 为空，无法删除".to_string());
        }
        let url = format!(
            "{}?id=eq.{}",
            self.endpoint("box_label_preset"),
            url_encode(id)
        );
        let mut headers = self.headers();
        headers.insert(
            reqwest::header::HeaderName::from_static("prefer"),
            reqwest::header::HeaderValue::from_static("return=representation"),
        );
        let resp = self
            .inner
            .client
            .delete(url)
            .headers(headers)
            .send()
            .map_err(|e| format!("删除包装箱模板失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("删除包装箱模板失败: HTTP {} {}", status, text));
        }
        let rows: Vec<Value> = resp.json().unwrap_or_default();
        if rows.is_empty() {
            return Err("云端未删除任何记录（模板可能已不存在，或当前账号无删除权限）".to_string());
        }
        Ok(())
    }

    /// 读取 AI 知识库全部条目（云端 agent_knowledge 表，PC/移动端共用真源）。
    pub fn pull_agent_knowledge(&self) -> Result<Vec<String>, String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        let url = format!(
            "{}?select=entry&order=updated_at.desc",
            self.endpoint("agent_knowledge")
        );
        let resp = self
            .inner
            .client
            .get(url)
            .headers(self.headers())
            .send()
            .map_err(|e| format!("拉取 AI 知识库失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("拉取 AI 知识库失败: HTTP {} {}", status, text));
        }
        let arr: Vec<serde_json::Value> = resp
            .json()
            .map_err(|e| format!("解析 AI 知识库响应失败: {}", e))?;
        let mut out = Vec::new();
        for item in arr {
            if let Some(entry) = item.get("entry").and_then(serde_json::Value::as_str) {
                let entry = entry.trim();
                if !entry.is_empty() {
                    out.push(entry.to_string());
                }
            }
        }
        Ok(out)
    }

    /// 推送一条 AI 知识条目（upsert，entry 主键合并）。
    pub fn push_agent_knowledge(&self, entry: &str) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        let body = json!([{ "entry": entry, "updated_at": chrono::Utc::now().to_rfc3339() }]);
        let resp = self
            .inner
            .client
            .post(self.endpoint("agent_knowledge"))
            .headers(self.headers())
            .header("Prefer", "resolution=merge-duplicates,return=minimal")
            .body(body.to_string())
            .send()
            .map_err(|e| format!("推送 AI 知识库失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("推送 AI 知识库失败: HTTP {} {}", status, text));
        }
        Ok(())
    }

    /// 删除一条 AI 知识条目（按 entry 精确匹配）。
    pub fn delete_agent_knowledge(&self, entry: &str) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        let url = format!(
            "{}?entry=eq.{}",
            self.endpoint("agent_knowledge"),
            url_encode(entry)
        );
        let resp = self
            .inner
            .client
            .delete(url)
            .headers(self.headers())
            .send()
            .map_err(|e| format!("删除 AI 知识库失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("删除 AI 知识库失败: HTTP {} {}", status, text));
        }
        Ok(())
    }

    /// 读取 AI 跨会话记忆（云端 agent_memory 表，按 updated_at 倒序，取最近 [limit] 条）。
    pub fn pull_agent_memory(&self, limit: usize) -> Result<Vec<String>, String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        let url = format!(
            "{}?select=entry&order=updated_at.desc&limit={}",
            self.endpoint("agent_memory"),
            limit
        );
        let resp = self
            .inner
            .client
            .get(url)
            .headers(self.headers())
            .send()
            .map_err(|e| format!("拉取 AI 记忆失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("拉取 AI 记忆失败: HTTP {} {}", status, text));
        }
        let arr: Vec<serde_json::Value> = resp
            .json()
            .map_err(|e| format!("解析 AI 记忆响应失败: {}", e))?;
        let mut out = Vec::new();
        for item in arr {
            if let Some(entry) = item.get("entry").and_then(serde_json::Value::as_str) {
                let entry = entry.trim();
                if !entry.is_empty() {
                    out.push(entry.to_string());
                }
            }
        }
        Ok(out)
    }

    /// 追加一条 AI 记忆（upsert，entry 主键合并）。
    pub fn push_agent_memory(&self, entry: &str) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        let body = json!([{ "entry": entry, "updated_at": chrono::Utc::now().to_rfc3339() }]);
        let resp = self
            .inner
            .client
            .post(self.endpoint("agent_memory"))
            .headers(self.headers())
            .header("Prefer", "resolution=merge-duplicates,return=minimal")
            .body(body.to_string())
            .send()
            .map_err(|e| format!("推送 AI 记忆失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("推送 AI 记忆失败: HTTP {} {}", status, text));
        }
        Ok(())
    }
}

const STORAGE_BUCKET: &str = "mold-attachments";

/// 附件在 Storage 中的对象路径：{screwSpecId}/{attachmentId}
fn storage_path(screw_spec_id: &str, attachment_id: &str) -> String {
    format!("{}/{}", screw_spec_id, attachment_id)
}

impl SupabaseClient {
    /// 上传附件二进制到 Storage（覆盖同名对象）。
    pub fn upload_attachment(
        &self,
        screw_spec_id: &str,
        attachment_id: &str,
        bytes: &[u8],
    ) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(());
        }
        let url = format!(
            "{}/storage/v1/object/{}/{}",
            cfg.url.trim_end_matches('/'),
            STORAGE_BUCKET,
            storage_path(screw_spec_id, attachment_id)
        );
        let resp = self
            .inner
            .client
            .post(url)
            .headers(self.headers())
            .header("x-upsert", "true")
            .body(bytes.to_vec())
            .send()
            .map_err(|e| format!("上传附件失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("上传附件失败: HTTP {} {}", status, text));
        }
        Ok(())
    }

    /// 从 Storage 下载附件二进制。
    /// 优先走 CF Worker 附件代理（cy.thefish.icu/att，与 Web 端同链路）：国内直连
    /// supabase.co 大文件下载常被中途重置（reqwest 表现为 "error decoding response body"）；
    /// 代理失败（未登录 401 / Worker 不可达）回退直连 Storage。
    pub fn download_attachment(
        &self,
        screw_spec_id: &str,
        attachment_id: &str,
    ) -> Result<Vec<u8>, String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Err("Supabase 未配置".to_string());
        }
        const CF_ATT_BASE: &str = "https://cy.thefish.icu/att";
        let direct_url = format!(
            "{}/storage/v1/object/{}/{}",
            cfg.url.trim_end_matches('/'),
            STORAGE_BUCKET,
            storage_path(screw_spec_id, attachment_id)
        );
        let fetch_bytes = |url: &str, label: &str| -> Result<Vec<u8>, String> {
            let resp = self
                .inner
                .client
                .get(url)
                .headers(self.headers())
                .send()
                .map_err(|e| format!("下载附件失败({label}): {}", e))?;
            if !self.ok(&resp) {
                let status = resp.status();
                let text = resp.text().unwrap_or_default();
                return Err(format!("下载附件失败({label}): HTTP {} {}", status, text));
            }
            resp.bytes()
                .map(|b| b.to_vec())
                .map_err(|e| format!("读取附件响应失败({label}): {}", e))
        };
        let proxy_url = format!("{}/{}/{}", CF_ATT_BASE, screw_spec_id, attachment_id);
        match fetch_bytes(&proxy_url, "代理") {
            Ok(bytes) => Ok(bytes),
            Err(proxy_err) => {
                // 未登录（Worker 401）时直接走直连并保留其错误；其余情况带回双方原因
                fetch_bytes(&direct_url, "直连").map_err(|direct_err| {
                    format!("{}；{}", proxy_err, direct_err)
                })
            }
        }
    }

    /// 从 Storage 删除附件对象（不存在时视为成功）。
    pub fn delete_attachment(
        &self,
        screw_spec_id: &str,
        attachment_id: &str,
    ) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(());
        }
        let url = format!(
            "{}/storage/v1/object/{}/{}",
            cfg.url.trim_end_matches('/'),
            STORAGE_BUCKET,
            storage_path(screw_spec_id, attachment_id)
        );
        let mut headers = self.headers();
        headers.remove(reqwest::header::CONTENT_TYPE);
        let resp = self
            .inner
            .client
            .delete(url)
            .headers(headers)
            .send()
            .map_err(|e| format!("删除附件失败: {}", e))?;
        if !self.ok(&resp) && resp.status() != reqwest::StatusCode::NOT_FOUND {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("删除附件失败: HTTP {} {}", status, text));
        }
        Ok(())
    }

    /// 拉取云端附件元数据全量（attachments_meta）。PWA/其他端上传的附件靠此同步到本地索引。
    /// 分页拉取（每页 1000 行）：此前 limit=5000 截断后，"seen ids 对账删除"会误删最旧的本地附件。
    pub fn pull_attachment_metas(&self) -> Result<Vec<Value>, String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(Vec::new());
        }
        const PAGE: usize = 1000;
        const HARD_LIMIT: usize = 200_000;
        let mut all: Vec<Value> = Vec::new();
        let mut offset = 0usize;
        loop {
            let url = format!(
                "{}?select=*&order=id.asc&offset={}&limit={}",
                self.endpoint("attachments_meta"),
                offset,
                PAGE
            );
            let resp = self
                .inner
                .client
                .get(url)
                .headers(self.headers())
                .send()
                .map_err(|e| format!("拉取附件元数据失败: {}", e))?;
            if !self.ok(&resp) {
                let status = resp.status();
                let text = resp.text().unwrap_or_default();
                return Err(format!("拉取附件元数据失败: HTTP {} {}", status, text));
            }
            let text = resp.text().unwrap_or_default();
            let page: Vec<Value> =
                serde_json::from_str(&text).map_err(|e| format!("解析附件元数据失败: {}", e))?;
            let page_len = page.len();
            all.extend(page);
            if page_len < PAGE || all.len() >= HARD_LIMIT {
                break;
            }
            offset += PAGE;
        }
        Ok(all)
    }

    /// 推送附件元数据到 attachments_meta（upsert）。
    pub fn push_attachment_meta(
        &self,
        meta: &crate::attachments::ScrewAttachment,
    ) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(());
        }
        let obj = json!([{
            "id": meta.id,
            "screwSpecId": meta.screw_spec_id,
            "displayName": meta.display_name,
            "fileName": meta.file_name,
            "mimeType": meta.mime_type,
            "size": meta.size,
            "relativePath": meta.relative_path,
            "annotations": meta.annotations,
            "sortOrder": meta.sort_order,
            "createdAt": meta.created_at,
            // 推送编辑时间（RFC3339 带时区）：跨端 last-write-wins 的依据；
            // 不推的话云端 timestamptz 只在插入时取默认值，PC 端重命名/标注永远无法传播到其他端
            "updated_at": crate::attachments::rfc3339_or_now(&meta.updated_at),
        }]);
        let resp = self
            .inner
            .client
            .post(self.endpoint("attachments_meta"))
            .headers(self.headers())
            .header("Prefer", "resolution=merge-duplicates,return=minimal")
            .body(obj.to_string())
            .send()
            .map_err(|e| format!("推送附件元数据失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("推送附件元数据失败: HTTP {} {}", status, text));
        }
        Ok(())
    }

    /// 删除附件元数据。
    pub fn delete_attachment_meta(&self, attachment_id: &str) -> Result<(), String> {
        let cfg = self.cfg();
        if !cfg.is_configured() {
            return Ok(());
        }
        let filter = format!("id=eq.\"{}\"", attachment_id.replace('"', "\"\""));
        let url = format!("{}?{}", self.endpoint("attachments_meta"), filter);
        let resp = self
            .inner
            .client
            .delete(url)
            .headers(self.headers())
            .send()
            .map_err(|e| format!("删除附件元数据失败: {}", e))?;
        if !self.ok(&resp) {
            let status = resp.status();
            let text = resp.text().unwrap_or_default();
            return Err(format!("删除附件元数据失败: HTTP {} {}", status, text));
        }
        Ok(())
    }
}

/// 简单 URL 编码（用于 PostgREST 过滤值中的非安全字符）。
/// 会话 id 通常为 [A-Za-z0-9_-]，此函数保证过滤值不破坏查询串。
fn url_encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char);
            }
            _ => {
                out.push('%');
                out.push_str(&format!("{:02X}", b));
            }
        }
    }
    out
}

#[cfg(test)]
mod auth_smoke_tests {
    use super::*;

    /// 云端冒烟测试：验证「未登录（无 Auth 会话）时业务数据不可读」。
    /// 内置固定账号已禁用，登录必须由用户提供员工账号（username@mold.local）。
    /// 需要编译期注入 SUPABASE_URL / SUPABASE_PUBLISHABLE_KEY，
    /// 默认 ignore，显式执行：cargo test auth_smoke -- --ignored
    #[test]
    #[ignore = "需要 .dev 编译期环境变量的云端真实请求"]
    fn auth_smoke_anonymous_denied() {
        let client = SupabaseClient::new(builtin_default_config(), None);
        assert!(client.is_configured(), "内置配置未注入（缺少编译期环境变量）");
        assert!(!client.is_logged_in(), "未登录状态下不应有会话");

        // 未登录：anon 角色受 RLS 约束，业务表应读不到（空集或 403）。
        let rows = client.pull_table("螺丝规格表", None).expect("拉取螺丝规格表失败");
        assert!(rows.is_empty(), "未登录不应读到业务数据（RLS 应拦截 anon）");
    }
}
