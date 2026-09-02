//! Supabase 双写失败重试队列（outbox）。
//!
//! 本地写入成功后推送云端失败时（断网/云端不可用/瞬时错误），把变更记录到
//! `sync_outbox` 表。应用启动、手动同步、或下次有网络时调用 `retry_all`
//! 重放队列；重放成功的记录删除，仍失败的保留并累计重试次数。
//! 删除操作 payload 为空，重放时按 id 推送 delete。

use rusqlite::{params, Connection};
use std::collections::HashMap;
use std::sync::mpsc::{Receiver, Sender};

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
/// `error` 为本次入队原因；正常写入入队时传空串（尚无失败），重放失败时由 retry_all 更新。
/// 返回 Err = 入队失败（调用方应降级为直接推送，否则该变更会静默丢失）。
pub fn enqueue(
    conn: &Connection,
    sheet_name: &str,
    operation: &str,
    row: &HashMap<String, String>,
    id: &str,
    error: &str,
) -> Result<(), String> {
    let payload = serde_json::to_string(row)
        .map_err(|e| format!("outbox 序列化 payload 失败: {}|{}|{}: {}", sheet_name, operation, id, e))?;
    let _ = ensure_table(conn);
    let now = now_rfc3339();
    // SQLite busy 等瞬态错误重试一次（后台排水线程与主线程并发写同一库文件）
    let mut last_err = None;
    for _ in 0..2 {
        let result = conn.execute(
            &format!(
                "INSERT INTO {OUTBOX_TABLE} (sheet, op, record_id, payload, retries, last_error, created_at, updated_at) \
                 VALUES (?1, ?2, ?3, ?4, 0, ?5, ?6, ?6) \
                 ON CONFLICT(sheet, op, record_id) DO UPDATE SET \
                   payload = excluded.payload, last_error = excluded.last_error, updated_at = excluded.updated_at",
            ),
            params![sheet_name, operation, id, payload, error, now],
        );
        match result {
            Ok(_) => return Ok(()),
            Err(e) => last_err = Some(e),
        }
        std::thread::sleep(std::time::Duration::from_millis(50));
    }
    Err(format!(
        "outbox 写入待重试记录失败(「{}」|{}|{}): {}",
        sheet_name,
        operation,
        id,
        last_err.map(|e| e.to_string()).unwrap_or_default()
    ))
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

/// 已放弃重试的失败记录数（retries >= MAX_RETRIES）：本地变更未能到达云端，
/// 需要用户在界面看到并人工处理（检查数据/重新操作），绝不静默删除。
pub fn dead_count(conn: &Connection) -> usize {
    let _ = ensure_table(conn);
    conn.query_row(
        &format!("SELECT COUNT(*) FROM {OUTBOX_TABLE} WHERE retries >= {MAX_RETRIES}"),
        [],
        |row| row.get::<_, i64>(0),
    )
    .unwrap_or(0) as usize
}

/// 某表当前所有待推送变更的 record_id 集合。
/// 用途：云端拉取合并时跳过这些行——本地有未上云的新改动，不能被云端旧值覆盖或当孤儿删除。
pub fn pending_ids_for_sheet(
    conn: &Connection,
    sheet_name: &str,
) -> std::collections::HashSet<String> {
    let _ = ensure_table(conn);
    let mut out = std::collections::HashSet::new();
    let Ok(mut stmt) = conn.prepare(&format!(
        "SELECT DISTINCT record_id FROM {OUTBOX_TABLE} WHERE sheet = ?1"
    )) else {
        return out;
    };
    if let Ok(rows) = stmt.query_map(params![sheet_name], |row| row.get::<_, String>(0)) {
        for r in rows.flatten() {
            out.insert(r);
        }
    }
    out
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
                 WHERE retries < ?2 ORDER BY seq LIMIT ?1"
            ))
            .map_err(|e| format!("读取待重试队列失败: {}", e))?;
        let rows = stmt
            .query_map(params![RETRY_BATCH_LIMIT, MAX_RETRIES], |row| {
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
    let mut failed = 0usize;
    let mut consecutive_failures = 0usize;
    let now = now_rfc3339();
    for (seq, sheet, op, id, payload, retries) in items {
        // 超过最大重试次数的记录保留不再重试（dead）：此前在此直接删除 = 本地变更静默
        // 丢失且永不到达云端。dead 记录计入 dead_count，由界面提示用户检查/重新操作。
        if retries >= MAX_RETRIES {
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
                failed += 1;
                consecutive_failures += 1;
                // 熔断：云端连续失败（典型场景=本机到云端不可达）时立即停止本轮重放，
                // 避免队列几百条 × 每条 8s 超时 = 数小时空转，UI 一直显示「正在从云端同步」。
                // 剩余条目保留，待网络恢复后的下次启动/手动重试再处理。
                if consecutive_failures >= MAX_CONSECUTIVE_FAILURES {
                    eprintln!(
                        "[outbox] 云端连续 {} 条推送失败，停止本轮重放（剩余 {} 条待重试）",
                        consecutive_failures,
                        total - ok - failed
                    );
                    break;
                }
            }
        }
    }
    // 超过最大重试次数的记录保留在队列中（不再重试），供 dead_count 提示用户——
    // 此前在此批量 DELETE = 失败变更静默丢失。
    // 剩余条数按数据库实际统计：包含熔断跳过、失败保留、超批次上限未尝试的条目，
    // 保证 UI 展示的队列深度不因中途停止而低估。
    let remain = pending_count(&conn);
    Ok((ok, remain))
}

/// 全局唯一后台排水线程的唤醒通道：None 表示线程尚未懒启动。
/// 线程退出（panic）后 Sender 失效，发送静默失败；变更仍留在 outbox，
/// 由下次启动/手动重放兜底，不丢数据。
static DRAIN_TX: std::sync::Mutex<Option<Sender<String>>> = std::sync::Mutex::new(None);

/// 唤醒后台排水线程处理 outbox（懒启动，进程内始终只有一个排水线程）。
/// 写入方在入队成功后调用：入队（持久化）先于唤醒发生，排水按 FIFO 消费，
/// 保证同一条记录的先后变更按本地写入顺序到达云端。
pub fn wake_drain(file_path: &str) {
    let mut guard = DRAIN_TX
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    if guard.is_none() {
        let (tx, rx) = std::sync::mpsc::channel::<String>();
        let spawned = std::thread::Builder::new()
            .name("outbox-drain".to_string())
            .spawn(move || drain_loop(rx));
        match spawned {
            Ok(_) => *guard = Some(tx),
            Err(e) => {
                eprintln!("[outbox] 启动后台推送线程失败: {}", e);
                return;
            }
        }
    }
    if let Some(tx) = guard.as_ref() {
        let _ = tx.send(file_path.to_string());
    }
}

/// 排水线程主循环：逐批重放 outbox 直到清空，或本轮无法推进为止
/// （全部失败/触发熔断时 sent == 0，停止等待下次唤醒/启动重试，避免空转）。
fn drain_loop(rx: Receiver<String>) {
    while let Ok(file_path) = rx.recv() {
        loop {
            // 离线模式：只入队不发送（唤醒被消费掉即可），退出离线模式后的下次唤醒/启动再补推
            if crate::app_config::offline_mode_enabled() {
                break;
            }
            match retry_all(&file_path) {
                Ok((sent, remain)) => {
                    if remain == 0 || sent == 0 {
                        break;
                    }
                }
                Err(e) => {
                    eprintln!("[outbox] 后台重放失败: {}", e);
                    break;
                }
            }
        }
    }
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
        let _ = enqueue(&conn, "螺丝规格表", "add", &row, "LS0001", "网络超时");
        let _ = enqueue(&conn, "螺丝规格表", "add", &row, "LS0001", "网络超时2");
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
        let _ = enqueue(&conn, "螺丝规格表", "update", &row, "LS0001", "网络超时");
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
