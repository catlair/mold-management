//! 操作日志：记录用户对业务数据的增删改与导入操作。
//! - 独立于 excel::SHEETS 的业务表，不参与 Excel 导入导出、指纹计算与库存汇总。
//! - 日志写入同一 SQLite 数据文件，随备份与 WebDAV 同步一起保存。
//! - 保留策略：超过 RETAIN_DAYS 的旧日志被清理；总量超过 MAX_ROWS 时保留最新部分。
//! - 双写：本地 SQLite（离线兜底）+ 云端 Supabase operation_log（跨端统一查看）。
//!   user/platform/device 记录「谁、从哪个平台、哪台设备」触发。

use rusqlite::{params, Connection};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

pub const LOG_TABLE: &str = "operation_log";
/// 日志保留天数（"保留长一点"：默认一年）
pub const RETAIN_DAYS: i64 = 365;
/// 日志最多保留条数
pub const MAX_ROWS: i64 = 50_000;

/// 桌面端固定身份：无登录 → 匿名用户；平台名桌面；设备用持久化 uuid。
const PLATFORM_DESKTOP: &str = "桌面";
const USER_ANONYMOUS: &str = "匿名用户";

/// 桌面端日志身份上下文（启动时种子一次，全局共享）。
pub struct OplogContext {
    /// 设备唯一标识（持久化在用户数据目录，不随 DB/WebDAV 同步）。
    pub device_id: String,
    /// 云端写入客户端（可选；未配置时跳过云端推送）。
    pub cloud: Option<crate::supabase::SupabaseClient>,
}

static OPLOG_CTX: OnceLock<OplogContext> = OnceLock::new();

/// 设置全局日志上下文（应用启动时调用一次）。
pub fn init_context(
    config_dir: PathBuf,
    cloud: Option<crate::supabase::SupabaseClient>,
) {
    let device_id = load_or_create_device_id(&config_dir);
    let _ = OPLOG_CTX.set(OplogContext { device_id, cloud });
}

/// 读取（不存在则创建）设备 ID：写入 `config_dir/device_id`（per-machine）。
fn load_or_create_device_id(config_dir: &Path) -> String {
    let path = config_dir.join("device_id");
    if let Ok(existing) = std::fs::read_to_string(&path) {
        let trimmed = existing.trim().to_string();
        if !trimmed.is_empty() {
            return trimmed;
        }
    }
    let id = uuid::Uuid::new_v4().simple().to_string();
    if let Some(parent) = path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let _ = std::fs::write(&path, &id);
    id
}

fn ctx() -> &'static OplogContext {
    // 若未初始化（极端情况），用临时设备 ID 兜底，避免 panic。
    OPLOG_CTX.get_or_init(|| OplogContext {
        device_id: uuid::Uuid::new_v4().simple().to_string(),
        cloud: None,
    })
}

/// 幂等创建操作日志表，并迁移补 user/platform/device 列。
pub fn ensure_table(conn: &Connection) -> Result<(), String> {
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS operation_log (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts INTEGER NOT NULL,
            table_name TEXT NOT NULL,
            operation TEXT NOT NULL,
            record_id TEXT,
            summary TEXT NOT NULL,
            user TEXT NOT NULL DEFAULT '匿名用户',
            platform TEXT NOT NULL DEFAULT '桌面',
            device TEXT
        );",
    )
    .map_err(|e| format!("创建操作日志表失败: {}", e))?;
    // 兼容旧库：幂等补齐新增列。
    for (col, ddl) in [
        ("user", "ALTER TABLE operation_log ADD COLUMN user TEXT NOT NULL DEFAULT '匿名用户'"),
        ("platform", "ALTER TABLE operation_log ADD COLUMN platform TEXT NOT NULL DEFAULT '桌面'"),
        ("device", "ALTER TABLE operation_log ADD COLUMN device TEXT"),
    ] {
        if !column_exists(conn, col)? {
            conn.execute_batch(ddl)
                .map_err(|e| format!("迁移操作日志列 {} 失败: {}", col, e))?;
        }
    }
    Ok(())
}

fn column_exists(conn: &Connection, column: &str) -> Result<bool, String> {
    let mut stmt = conn
        .prepare("SELECT COUNT(*) FROM pragma_table_info('operation_log') WHERE name = ?1")
        .map_err(|e| format!("检查操作日志列失败: {}", e))?;
    let count: i64 = stmt
        .query_row(params![column], |row| row.get(0))
        .map_err(|e| format!("检查操作日志列失败: {}", e))?;
    Ok(count > 0)
}

fn now_unix() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// 写入一条操作日志（本地 + 云端双写；随后顺带清理过期日志）。
/// 桌面端固定身份：匿名用户 / 桌面 / 设备ID。
pub fn log_operation(
    conn: &Connection,
    table_name: &str,
    operation: &str,
    record_id: &str,
    summary: &str,
) -> Result<(), String> {
    ensure_table(conn)?;
    let user = USER_ANONYMOUS.to_string();
    let platform = PLATFORM_DESKTOP.to_string();
    let device = ctx().device_id.clone();
    let ts = now_unix();
    conn.execute(
        &format!(
            "INSERT INTO {} (ts, table_name, operation, record_id, summary, user, platform, device) \
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
            LOG_TABLE
        ),
        params![ts, table_name, operation, record_id, summary, user, platform, device],
    )
    .map_err(|e| format!("写入操作日志失败: {}", e))?;
    let _ = cleanup(conn);
    push_to_cloud(ts, table_name, operation, record_id, summary, &user, &platform, &device);
    Ok(())
}

/// 推送日志到云端 Supabase operation_log（尽力而为，失败仅告警不阻塞主流程）。
fn push_to_cloud(
    ts: i64,
    table_name: &str,
    operation: &str,
    record_id: &str,
    summary: &str,
    user: &str,
    platform: &str,
    device: &str,
) {
    let Some(client) = ctx().cloud.clone() else { return };
    if !client.is_configured() {
        return;
    }
    let obj = json!([{
        "ts": ts,
        "tableName": table_name,
        "operation": operation,
        "recordId": record_id,
        "summary": summary,
        "user": user,
        "platform": platform,
        "device": device,
    }]);
    if let Err(e) = client.insert_json("operation_log", &obj) {
        eprintln!("推送操作日志到云端失败: {}", e);
    }
}

/// 清理过期/超量日志（每次写入后顺带执行，成本低）。
fn cleanup(conn: &Connection) -> Result<(), String> {
    let cutoff = now_unix() - RETAIN_DAYS * 86_400;
    conn.execute(
        &format!("DELETE FROM {} WHERE ts < ?1", LOG_TABLE),
        params![cutoff],
    )
    .map_err(|e| format!("清理过期操作日志失败: {}", e))?;
    conn.execute(
        &format!(
            "DELETE FROM {} WHERE id NOT IN (SELECT id FROM {} ORDER BY id DESC LIMIT ?1)",
            LOG_TABLE, LOG_TABLE
        ),
        params![MAX_ROWS],
    )
    .map_err(|e| format!("限制操作日志数量失败: {}", e))?;
    Ok(())
}

/// 日志总条数。
pub fn count_logs(conn: &Connection) -> Result<i64, String> {
    ensure_table(conn)?;
    conn.query_row(&format!("SELECT COUNT(*) FROM {}", LOG_TABLE), [], |row| {
        row.get::<_, i64>(0)
    })
    .map_err(|e| format!("统计操作日志失败: {}", e))
}

/// 按时间倒序取日志（最新在前）。
pub fn get_logs(conn: &Connection, limit: i64, offset: i64) -> Result<Vec<Value>, String> {
    ensure_table(conn)?;
    let mut stmt = conn
        .prepare(&format!(
            "SELECT id, ts, table_name, operation, record_id, summary, user, platform, device \
             FROM {} ORDER BY id DESC LIMIT ?1 OFFSET ?2",
            LOG_TABLE
        ))
        .map_err(|e| format!("查询操作日志失败: {}", e))?;
    let rows = stmt
        .query_map(params![limit, offset], |row| {
            Ok(json!({
                "id": row.get::<_, i64>(0)?,
                "ts": row.get::<_, i64>(1)?,
                "tableName": row.get::<_, String>(2)?,
                "operation": row.get::<_, String>(3)?,
                "recordId": row.get::<_, Option<String>>(4)?.unwrap_or_default(),
                "summary": row.get::<_, String>(5)?,
                "user": row.get::<_, String>(6)?,
                "platform": row.get::<_, String>(7)?,
                "device": row.get::<_, Option<String>>(8)?.unwrap_or_default(),
            }))
        })
        .map_err(|e| format!("查询操作日志失败: {}", e))?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("读取操作日志失败: {}", e))?;
    Ok(rows)
}

/// 清空全部操作日志。
pub fn clear_logs(conn: &Connection) -> Result<(), String> {
    ensure_table(conn)?;
    conn.execute(&format!("DELETE FROM {}", LOG_TABLE), [])
        .map_err(|e| format!("清空操作日志失败: {}", e))?;
    Ok(())
}
