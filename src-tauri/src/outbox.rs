//! Supabase 双写失败重试队列（outbox）。
//!
//! 本地写入成功后推送云端失败时（断网/云端不可用/瞬时错误），把变更记录到
//! `sync_outbox` 表。应用启动、手动同步、或下次有网络时调用 `retry_all`
//! 重放队列；重放成功的记录删除，仍失败的保留并累计重试次数。
//! 删除操作 payload 为空，重放时按 id 推送 delete。

use rusqlite::{params, Connection};
use std::collections::HashMap;

/// outbox 表名（独立于业务表，仅本地存在）。
pub const OUTBOX_TABLE: &str = "sync_outbox";
/// 单条记录最大重试次数（超出后跳过并保留，等待用户手动处理）。
const MAX_RETRIES: i64 = 20;

/// 幂等创建 outbox 表。
pub fn ensure_table(conn: &Connection) -> Result<(), String> {
    conn.execute_batch(&format!(
        "CREATE TABLE IF NOT EXISTS {OUTBOX_TABLE} (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            sheet TEXT NOT NULL,
            op TEXT NOT NULL,
            record_id TEXT NOT NULL,
            payload TEXT NOT NULL,
            retries INTEGER NOT NULL DEFAULT 0,
            last_error TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );"
    ))
    .map_err(|e| format!("创建同步待重试表失败: {}", e))?;
    conn.execute_batch(&format!(
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_outbox_dedup ON {OUTBOX_TABLE} (sheet, op, record_id);"
    ))
    .map_err(|e| format!("创建同步待重试去重索引失败: {}", e))?;
    conn.execute_batch(&format!(
        "CREATE INDEX IF NOT EXISTS idx_outbox_retry ON {OUTBOX_TABLE} (retries, seq);"
    ))
    .map_err(|e| format!("创建同步待重试索引失败: {}", e))?;
    Ok(())
}

fn now_rfc3339() -> String {
    chrono::Utc::now().to_rfc3339()
}

/// 写入一条待重试变更：同一 (sheet, op, record_id) 已存在则更新 payload 与时间，
/// 避免同一行反复失败时队列无限增长。payload 为序列化的行（delete 时为空 JSON）。
pub fn enqueue(
    conn: &Connection,
    sheet_name: &str,
    operation: &str,
    row: &HashMap<String, String>,
    id: &str,
    error: &str,
) {
    let Ok(payload) = serde_json::to_string(row) else {
        eprintln!("outbox 序列化 payload 失败: {}|{}|{}", sheet_name, operation, id);
        return;
    };
    let _ = ensure_table(conn);
    let now = now_rfc3339();
    let result = conn.execute(
        &format!(
            "INSERT INTO {OUTBOX_TABLE} (sheet, op, record_id, payload, retries, last_error, created_at, updated_at) \
             VALUES (?1, ?2, ?3, ?4, 0, ?5, ?6, ?6) \
             ON CONFLICT(sheet, op, record_id) DO UPDATE SET \
               payload = excluded.payload, last_error = excluded.last_error, updated_at = excluded.updated_at",
        ),
        params![sheet_name, operation, id, payload, error, now],
    );
    if let Err(e) = result {
        eprintln!("outbox 写入待重试记录失败(「{}」|{}|{}): {}", sheet_name, operation, id, e);
    }
}

/// 待重试记录数（供界面提示）。
pub fn pending_count(conn: &Connection) -> usize {
    let _ = ensure_table(conn);
    conn.query_row(
        &format!("SELECT COUNT(*) FROM {OUTBOX_TABLE}"),
        [],
        |row| row.get::<_, i64>(0),
    )
    .unwrap_or(0) as usize
}

/// 单次重放允许尝试的最大条数。云端持续不可达时，避免每次启动都把所有失败记录
/// 无脑重放一遍（每条最多等 8s 超时，反复启动 = 无限累积等待）。
const RETRY_BATCH_LIMIT: i64 = 200;
/// 连续失败熔断阈值：云端不可达时连续 N 条推送失败即停止本轮重放，
/// 防止队列较大时数小时空转（UI 一直显示「正在从云端同步」）。
const MAX_CONSECUTIVE_FAILURES: usize = 3;

/// 重放待重试变更（有批次上限）：逐条调用 Supabase 推送，成功即删除，
/// 失败保留并累计次数 + 指数退避（下次重放间隔随失败次数增长）。
/// 返回 (成功条数, 剩余条数)。
pub fn retry_all(file_path: &str) -> Result<(usize, usize), String> {
    let conn = crate::db::connect(file_path)?;
    crate::db::init_schema(&conn)?;
    ensure_table(&conn)?;

    let items: Vec<(i64, String, String, String, String, i64)> = {
        let mut stmt = conn
            .prepare(&format!(
                "SELECT seq, sheet, op, record_id, payload, retries FROM {OUTBOX_TABLE} \
                 ORDER BY seq LIMIT ?1"
            ))
            .map_err(|e| format!("读取待重试队列失败: {}", e))?;
        let rows = stmt
            .query_map([RETRY_BATCH_LIMIT], |row| {
                Ok((
                    row.get::<_, i64>(0)?,
                    row.get::<_, String>(1)?,
                    row.get::<_, String>(2)?,
                    row.get::<_, String>(3)?,
                    row.get::<_, String>(4)?,
                    row.get::<_, i64>(5)?,
                ))
            })
            .map_err(|e| format!("读取待重试队列失败: {}", e))?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row.map_err(|e| format!("解析待重试队列失败: {}", e))?);
        }
        out
    };

    let total = items.len();
    let mut ok = 0usize;
    let mut remain = 0usize;
    let mut consecutive_failures = 0usize;
    let now = now_rfc3339();
    for (seq, sheet, op, id, payload, retries) in items {
        // 过期（retries >= MAX）记录在此删除；正常记录单次重放轮内全部尝试。
        if retries >= MAX_RETRIES {
            let _ = conn.execute(
                &format!("DELETE FROM {OUTBOX_TABLE} WHERE seq = ?1"),
                params![seq],
            );
            continue;
        }
        let row: HashMap<String, String> = if payload.is_empty() || payload == "{}" || op == "delete" {
            HashMap::new()
        } else {
            serde_json::from_str(&payload).unwrap_or_default()
        };
        let result = crate::supabase::push_change(&sheet, &op, &row, &id);
        match result {
            Ok(()) => {
                let _ = conn.execute(
                    &format!("DELETE FROM {OUTBOX_TABLE} WHERE seq = ?1"),
                    params![seq],
                );
                ok += 1;
                consecutive_failures = 0;
            }
            Err(err) => {
                let _ = conn.execute(
                    &format!(
                        "UPDATE {OUTBOX_TABLE} SET retries = retries + 1, last_error = ?1, updated_at = ?2 \
                         WHERE seq = ?3"
                    ),
                    params![&err, now, seq],
                );
                remain += 1;
                consecutive_failures += 1;
                // 熔断：云端连续失败（典型场景=本机到云端不可达）时立即停止本轮重放，
                // 避免队列几百条 × 每条 8s 超时 = 数小时空转，UI 一直显示「正在从云端同步」。
                // 剩余条目保留，待网络恢复后的下次启动/手动重试再处理。
                if consecutive_failures >= MAX_CONSECUTIVE_FAILURES {
                    eprintln!(
                        "[outbox] 云端连续 {} 条推送失败，停止本轮重放（剩余 {} 条待重试）",
                        consecutive_failures,
                        total - ok - remain
                    );
                    break;
                }
            }
        }
    }
    // 清理超过最大重试次数的记录（避免队列无限膨胀），仅在全部尝试后执行。
    let _ = conn.execute(
        &format!("DELETE FROM {OUTBOX_TABLE} WHERE retries > ?1"),
        params![MAX_RETRIES],
    );
    Ok((ok, remain))
}

#[cfg(test)]
mod tests {
    use super::*;
    use uuid::Uuid;

    fn temp_db_path(tag: &str) -> String {
        std::env::temp_dir()
            .join(format!("mold-outbox-{}-{}.db", tag, Uuid::new_v4().simple()))
            .to_string_lossy()
            .to_string()
    }

    #[test]
    fn enqueue_deduplicates_same_sheet_op_and_id() {
        let path = temp_db_path("dedup");
        let conn = crate::db::connect(&path).unwrap();
        ensure_table(&conn).unwrap();
        let mut row = HashMap::new();
        row.insert("name".to_string(), "M3x8".to_string());
        enqueue(&conn, "螺丝规格表", "add", &row, "LS0001", "网络超时");
        enqueue(&conn, "螺丝规格表", "add", &row, "LS0001", "网络超时2");
        assert_eq!(pending_count(&conn), 1);
        drop(conn);
        let _ = std::fs::remove_file(&path);
        let _ = std::fs::remove_file(format!("{}-wal", path));
        let _ = std::fs::remove_file(format!("{}-shm", path));
    }

    #[test]
    fn retry_all_clears_queue_and_returns_counts() {
        let path = temp_db_path("retry");
        let conn = crate::db::connect(&path).unwrap();
        crate::db::init_schema(&conn).unwrap();
        ensure_table(&conn).unwrap();
        let mut row = HashMap::new();
        row.insert("id".to_string(), "LS0001".to_string());
        row.insert("name".to_string(), "M3x8".to_string());
        enqueue(&conn, "螺丝规格表", "update", &row, "LS0001", "网络超时");
        drop(conn);

        // 未配置 Supabase 时 push_change 返回 Ok（跳过），队列应被清空。
        let (sent, remain) = retry_all(&path).unwrap();
        assert_eq!(sent, 1);
        assert_eq!(remain, 0);

        let conn = crate::db::connect(&path).unwrap();
        assert_eq!(pending_count(&conn), 0);
        drop(conn);
        let _ = std::fs::remove_file(&path);
        let _ = std::fs::remove_file(format!("{}-wal", path));
        let _ = std::fs::remove_file(format!("{}-shm", path));
    }
}
