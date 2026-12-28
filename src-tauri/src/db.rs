use crate::excel;
use rusqlite::{params, Connection, OptionalExtension};
use sha2::{Digest, Sha256};
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::time::Duration;

const SCHEMA_VERSION: &str = "1";

/// 打开（必要时创建）SQLite 数据库：WAL 模式 + busy_timeout，桌面单机足够可靠。
pub fn connect(db_path: &str) -> Result<Connection, String> {
    if let Some(parent) = Path::new(db_path).parent() {
        std::fs::create_dir_all(parent)
            .map_err(|e| format!("创建数据目录失败「{}」: {}", parent.display(), e))?;
    }
    let conn =
        Connection::open(db_path).map_err(|e| format!("打开数据库失败「{}」: {}", db_path, e))?;
    conn.busy_timeout(Duration::from_secs(5))
        .map_err(|e| format!("设置数据库等待超时失败: {}", e))?;
    let _ = conn.pragma_update(None, "journal_mode", "WAL");
    Ok(conn)
}

fn sheet_table(sheet_name: &str) -> String {
    format!("\"{}\"", sheet_name.replace('"', "\"\""))
}

fn column_name(key: &str) -> String {
    format!("\"{}\"", key.replace('"', "\"\""))
}

/// 按 excel::SHEETS 定义创建全部业务表（幂等），并记录 schema 版本。
pub fn init_schema(conn: &Connection) -> Result<(), String> {
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);",
    )
    .map_err(|e| format!("创建元数据表失败: {}", e))?;
    for &(sheet_name, columns) in excel::SHEETS {
        let mut sql = format!("CREATE TABLE IF NOT EXISTS {} (", sheet_table(sheet_name));
        let mut first = true;
        for &(_, key) in columns {
            if !first {
                sql.push_str(", ");
            }
            first = false;
            sql.push_str(&format!("{} TEXT", column_name(key)));
        }
        sql.push_str(");");
        conn.execute_batch(&sql)
            .map_err(|e| format!("创建表「{}」失败: {}", sheet_name, e))?;
    }
    // 列迁移：补齐旧数据库里已存在但缺少的列（CREATE TABLE IF NOT EXISTS 不会新增列）。
    // 历史表现：SHEETS 后来给「冲头-螺丝规格关联」「牙板-螺丝规格关联」等加了 isPrimary 列，
    // 但用户旧库里这些表没有该列，写入时直接报 "has no column named isPrimary"。
    migrate_columns(conn)?;
    migrate_screw_customer_codes(conn)?;
    migrate_spec_remark_from_customer_codes(conn)?;
    ensure_unique_indexes(conn)?;
    conn.execute(
        "INSERT OR REPLACE INTO meta (key, value) VALUES ('schema_version', ?1)",
        params![SCHEMA_VERSION],
    )
    .map_err(|e| format!("记录 schema 版本失败: {}", e))?;
    Ok(())
}

/// 列迁移：为已存在但缺少某些列的旧表补齐 SHEETS 定义中的列。
/// 旧数据库在建表后，若 SHEETS 定义新增了列（如关联表的 isPrimary），
/// `CREATE TABLE IF NOT EXISTS` 不会自动加列，导致写入报 "has no column named xxx"。
/// 此处比对表实际列与定义列，对缺失列执行 ALTER TABLE ADD COLUMN（幂等）。
fn migrate_columns(conn: &Connection) -> Result<(), String> {
    for &(sheet_name, columns) in excel::SHEETS {
        let existing: Vec<String> = {
            let mut stmt = conn
                .prepare(&format!("PRAGMA table_info({});", sheet_table(sheet_name)))
                .map_err(|e| format!("读取表「{}」结构失败: {}", sheet_name, e))?;
            let rows = stmt
                .query_map([], |row| row.get::<usize, String>(1))
                .map_err(|e| format!("读取表「{}」列失败: {}", sheet_name, e))?;
            let mut cols = Vec::new();
            for r in rows {
                cols.push(r.map_err(|e| format!("读取表「{}」列名失败: {}", sheet_name, e))?);
            }
            cols
        };
        for &(_, key) in columns {
            if existing.iter().any(|c| c == key) {
                continue;
            }
            conn.execute_batch(&format!(
                "ALTER TABLE {} ADD COLUMN {} TEXT;",
                sheet_table(sheet_name),
                column_name(key)
            ))
            .map_err(|e| format!("为表「{}」补齐列「{}」失败: {}", sheet_name, key, e))?;
        }
    }
    Ok(())
}

/// 迁移旧「螺丝规格表」上的客户字段到「螺丝客户编号表」（一规格多客户编号）。
/// 幂等：meta 键 `screw_customer_code_migrated=1` 标记；旧列保留在库里但清空不再读写。
/// 旧行只要有 customer/externalId/customerInventoryCode/plating/remark 任一非空 → 生成一条编号行。
fn migrate_screw_customer_codes(conn: &Connection) -> Result<(), String> {
    if meta_get(conn, "screw_customer_code_migrated")?.as_deref() == Some("1") {
        return Ok(());
    }
    // 旧库才可能有这些列；新库直接标记完成。
    let has_legacy = conn
        .prepare("PRAGMA table_info(\"螺丝规格表\")")
        .map_err(|e| format!("读取螺丝规格表结构失败: {}", e))?
        .query_map([], |row| row.get::<_, String>(1))
        .map_err(|e| format!("读取螺丝规格表列失败: {}", e))?
        .filter_map(|r| r.ok())
        .any(|name| name == "customer");
    if has_legacy {
        let mut next_seq: u32 = max_sequential_id(conn, "螺丝客户编号表", "KH").unwrap_or(0);
        // 备注 remark 不跟着客户走：它属于螺丝规格本身，留在「螺丝规格表」里
        let mut stmt = conn
            .prepare("SELECT id, customer, externalId, customerInventoryCode, plating FROM \"螺丝规格表\"")
            .map_err(|e| format!("读取螺丝规格表旧客户字段失败: {}", e))?;
        let rows: Vec<(String, String, String, String, String)> = stmt
            .query_map([], |row| {
                Ok((
                    row.get::<_, Option<String>>(0)?.unwrap_or_default(),
                    row.get::<_, Option<String>>(1)?.unwrap_or_default(),
                    row.get::<_, Option<String>>(2)?.unwrap_or_default(),
                    row.get::<_, Option<String>>(3)?.unwrap_or_default(),
                    row.get::<_, Option<String>>(4)?.unwrap_or_default(),
                ))
            })
            .map_err(|e| format!("读取螺丝规格表旧客户字段失败: {}", e))?
            .filter_map(|r| r.ok())
            .collect();
        let tx = conn.unchecked_transaction().map_err(|e| format!("开启迁移事务失败: {}", e))?;
        for (spec_id, customer, external_id, inventory_code, plating) in rows {
            if customer.trim().is_empty()
                && external_id.trim().is_empty()
                && inventory_code.trim().is_empty()
                && plating.trim().is_empty()
            {
                continue;
            }
            if spec_id.trim().is_empty() {
                continue;
            }
            next_seq += 1;
            let code_id = format!("KH{:04}", next_seq);
            tx.execute(
                "INSERT OR REPLACE INTO \"螺丝客户编号表\" (id, screwSpecId, customer, externalId, customerInventoryCode, plating)                  VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                params![code_id, spec_id, customer, external_id, inventory_code, plating],
            )
            .map_err(|e| format!("迁移螺丝客户编号失败: {}", e))?;
        }
        tx.commit().map_err(|e| format!("提交螺丝客户编号迁移失败: {}", e))?;
        // 清空旧客户列（列仍留在表里但不再使用）；备注列不动（备注归规格）
        conn.execute_batch(
            "UPDATE \"螺丝规格表\" SET customer='', externalId='', customerInventoryCode='', plating='';",
        )
        .map_err(|e| format!("清空螺丝规格表旧客户字段失败: {}", e))?;
    }
    meta_set(conn, "screw_customer_code_migrated", "1")?;
    Ok(())
}

/// 备注回迁：「螺丝客户编号表.remark」→「螺丝规格表.remark」。
/// 备注属于螺丝规格本身（一条规格一个备注），之前拆客户编号时把备注带进了客户编号表。
/// 规格备注为空时，把该规格下客户编号里的备注（去重后「；」连接）搬回规格表；然后清空客户编号表的备注。
/// 幂等：meta 键 `screw_spec_remark_migrated=1`。
fn migrate_spec_remark_from_customer_codes(conn: &Connection) -> Result<(), String> {
    if meta_get(conn, "screw_spec_remark_migrated")?.as_deref() == Some("1") {
        return Ok(());
    }
    // 新库的「螺丝客户编号表」可能已经没有 remark 列 → 直接标记完成
    let has_code_remark = conn
        .prepare("PRAGMA table_info(\"螺丝客户编号表\")")
        .map_err(|e| format!("读取螺丝客户编号表结构失败: {}", e))?
        .query_map([], |row| row.get::<_, String>(1))
        .map_err(|e| format!("读取螺丝客户编号表列失败: {}", e))?
        .filter_map(|r| r.ok())
        .any(|name| name == "remark");
    if !has_code_remark {
        meta_set(conn, "screw_spec_remark_migrated", "1")?;
        return Ok(());
    }
    let mut stmt = conn
        .prepare("SELECT screwSpecId, remark FROM \"螺丝客户编号表\" WHERE TRIM(COALESCE(remark,'')) <> '' ORDER BY rowid")
        .map_err(|e| format!("读取客户编号备注失败: {}", e))?;
    let rows: Vec<(String, String)> = stmt
        .query_map([], |row| {
            Ok((
                row.get::<_, Option<String>>(0)?.unwrap_or_default(),
                row.get::<_, Option<String>>(1)?.unwrap_or_default(),
            ))
        })
        .map_err(|e| format!("读取客户编号备注失败: {}", e))?
        .filter_map(|r| r.ok())
        .collect();
    drop(stmt);

    let mut by_spec: std::collections::BTreeMap<String, Vec<String>> = std::collections::BTreeMap::new();
    for (spec_id, remark) in rows {
        let spec_id = spec_id.trim().to_string();
        let remark = remark.trim().to_string();
        if spec_id.is_empty() || remark.is_empty() {
            continue;
        }
        let list = by_spec.entry(spec_id).or_default();
        if !list.iter().any(|v| v == &remark) {
            list.push(remark);
        }
    }
    let tx = conn.unchecked_transaction().map_err(|e| format!("开启备注迁移事务失败: {}", e))?;
    for (spec_id, remarks) in by_spec {
        let joined = remarks.join("；");
        tx.execute(
            "UPDATE \"螺丝规格表\" SET remark = ?1 WHERE id = ?2 AND TRIM(COALESCE(remark,'')) = ''",
            params![joined, spec_id],
        )
        .map_err(|e| format!("回填螺丝规格备注失败: {}", e))?;
    }
    tx.execute("UPDATE \"螺丝客户编号表\" SET remark = '' WHERE TRIM(COALESCE(remark,'')) <> ''", [])
        .map_err(|e| format!("清空客户编号备注失败: {}", e))?;
    tx.commit().map_err(|e| format!("提交备注迁移失败: {}", e))?;
    meta_set(conn, "screw_spec_remark_migrated", "1")?;
    Ok(())
}

/// 为所有含 id 列的业务表建立/补齐 id 唯一索引（幂等）。
/// 注意：索引名必须用「idx_表名」而非 ASCII 化——SQLite 索引名是数据库级全局唯一的，
/// 把中文表名替换成下划线会互相冲突，导致 `IF NOT EXISTS` 静默跳过、多数表永远无索引
/// （历史上曾因此出现 update 退化为追加重复行、AI 批量修改把表写翻倍的事故）。
/// 无 `id` 列的库存汇总表及其业务主键（Excel 导入导出与库存重算共用口径）。
const IDESS_TABLE_PK: &[(&str, &str)] = &[
    ("冲头库存汇总", "punchId"),
    ("牙板库存汇总", "dieId"),
    ("皮带库存汇总", "beltId"),
    ("主模具库存汇总", "mainMoldId"),
    ("剪刀库存汇总", "scissorId"),
    ("上冲库存汇总", "upperPunchId"),
];

pub fn ensure_unique_indexes(conn: &Connection) -> Result<(), String> {
    for &(sheet_name, columns) in excel::SHEETS {
        let has_id = columns.iter().any(|&(_, key)| key == "id");
        if !has_id {
            continue;
        }
        // 清理历史上 ASCII 化产生的冲突索引名（下划线串），避免冗余残留。
        for name in [
            "idx______",
            "idx_______",
            "idx________",
            "idx_________",
            "idx__________",
        ] {
            let _ = conn.execute_batch(&format!("DROP INDEX IF EXISTS \"{}\";", name));
        }
        let idx_name = format!("idx_{}", sheet_name);
        conn.execute_batch(&format!(
            "CREATE UNIQUE INDEX IF NOT EXISTS \"{}\" ON {} ({});",
            idx_name,
            sheet_table(sheet_name),
            column_name("id")
        ))
        .map_err(|e| format!("创建表「{}」唯一索引失败: {}", sheet_name, e))?;
    }
    // 无 id 列的库存汇总表：唯一索引建在各自业务主键上。
    // INSERT OR REPLACE 依赖唯一约束去重——没有索引时每次同步都会追加重复行
    // （历史上 update 退化为追加重复行的事故同理）。
    for (sheet_name, pk_col) in IDESS_TABLE_PK {
        let idx_name = format!("idx_{}", sheet_name);
        conn.execute_batch(&format!(
            "CREATE UNIQUE INDEX IF NOT EXISTS \"{}\" ON {} ({});",
            idx_name,
            sheet_table(sheet_name),
            column_name(pk_col)
        ))
        .map_err(|e| format!("创建表「{}」唯一索引失败: {}", sheet_name, e))?;
    }
    Ok(())
}

/// 按 id 更新记录（真正的 UPDATE 语义，不依赖 INSERT OR REPLACE 的冲突行为）。
/// data 中与 id 相同的键会被忽略，id 由 WHERE 条件确定。
pub fn update_row(
    conn: &Connection,
    sheet_name: &str,
    id: &str,
    data: &HashMap<String, String>,
) -> Result<(), String> {
    let keys = column_keys(sheet_name);
    let mut set_clauses: Vec<String> = Vec::new();
    let mut values: Vec<Option<String>> = Vec::new();
    for key in keys {
        if key == "id" {
            continue;
        }
        set_clauses.push(format!("{} = ?{}", column_name(key), set_clauses.len() + 1));
        values.push(data.get(key).cloned().filter(|v| !v.is_empty()));
    }
    if set_clauses.is_empty() {
        return Err("没有可更新的字段".to_string());
    }
    let sql = format!(
        "UPDATE {} SET {} WHERE {} = ?{}",
        sheet_table(sheet_name),
        set_clauses.join(", "),
        column_name("id"),
        set_clauses.len() + 1
    );
    let mut stmt = conn
        .prepare(&sql)
        .map_err(|e| format!("准备更新「{}」失败: {}", sheet_name, e))?;
    let params_ref: Vec<&dyn rusqlite::ToSql> = values
        .iter()
        .map(|value| match value {
            Some(text) => text as &dyn rusqlite::ToSql,
            None => &rusqlite::types::Null as &dyn rusqlite::ToSql,
        })
        .collect();
    let mut final_params = params_ref;
    final_params.push(&id);
    stmt.execute(final_params.as_slice())
        .map_err(|e| format!("更新「{}」失败: {}", sheet_name, e))?;
    Ok(())
}

fn column_keys(sheet_name: &str) -> Vec<&'static str> {
    excel::SHEETS
        .iter()
        .find(|(name, _)| *name == sheet_name)
        .map(|(_, columns)| columns.iter().map(|&(_, key)| key).collect())
        .unwrap_or_default()
}

/// 读取某表全部行（键为列 key）。
pub fn get_all(
    conn: &Connection,
    sheet_name: &str,
) -> Result<Vec<HashMap<String, String>>, String> {
    let keys = column_keys(sheet_name);
    let sql = format!("SELECT * FROM {}", sheet_table(sheet_name));
    let mut stmt = conn
        .prepare(&sql)
        .map_err(|e| format!("查询「{}」失败: {}", sheet_name, e))?;
    let rows = stmt
        .query_map([], |row| {
            let mut map = HashMap::new();
            // 按列名取数：旧库经 ALTER ADD COLUMN 把新增字段追加到表尾，
            // SELECT * 的列顺序与 SHEETS 定义顺序不一致，按位置取数会导致整列错位。
            for key in keys.iter() {
                let value: Option<String> = row.get(*key).unwrap_or(None);
                map.insert(key.to_string(), value.unwrap_or_default());
            }
            Ok(map)
        })
        .map_err(|e| format!("读取「{}」失败: {}", sheet_name, e))?;
    let mut items = Vec::new();
    for row in rows {
        items.push(row.map_err(|e| format!("解析「{}」行失败: {}", sheet_name, e))?);
    }
    Ok(items)
}

/// 按 id 读取单行：直接走 SQL WHERE id=?（依赖 id 唯一索引），避免全表扫描。
/// 表无 id 列时（如库存汇总）按旧逻辑回退全表查找并返回 None。
pub fn get_by_id(
    conn: &Connection,
    sheet_name: &str,
    id: &str,
) -> Result<Option<HashMap<String, String>>, String> {
    let keys = column_keys(sheet_name);
    if !keys.contains(&"id") {
        // 无 id 列的表：回退全表（历史上这里只用于有 id 的表）。
        let items = get_all(conn, sheet_name)?;
        return Ok(items
            .into_iter()
            .find(|item| item.get("id").map(|v| v == id).unwrap_or(false)));
    }
    let sql = format!(
        "SELECT * FROM {} WHERE {} = ?1",
        sheet_table(sheet_name),
        column_name("id")
    );
    let mut stmt = conn
        .prepare(&sql)
        .map_err(|e| format!("查询「{}」失败: {}", sheet_name, e))?;
    let mut rows = stmt
        .query_map(params![id], |row| {
            let mut map = HashMap::new();
            // 按列名取数，同上，避免旧库新增字段引起的整列错位。
            for key in keys.iter() {
                let value: Option<String> = row.get(*key).unwrap_or(None);
                map.insert(key.to_string(), value.unwrap_or_default());
            }
            Ok(map)
        })
        .map_err(|e| format!("查询「{}」失败: {}", sheet_name, e))?;
    match rows.next() {
        Some(row) => Ok(Some(row.map_err(|e| format!("解析「{}」行失败: {}", sheet_name, e))?)),
        None => Ok(None),
    }
}

/// 计算表内「前缀 + 1~4 位纯数字」id 的最大序号（如 CT0001 -> 1, CT0012 -> 12）。
/// 直接用 SQL 聚合，避免整表读取后再内存求 MAX。无 id 列的表返回 0。
pub fn max_sequential_id(
    conn: &Connection,
    sheet_name: &str,
    prefix: &str,
) -> Result<u32, String> {
    let keys = column_keys(sheet_name);
    if !keys.contains(&"id") {
        return Ok(0);
    }
    // 前缀 + 纯数字，总长 = 前缀长 + 1~4 位
    let sql = format!(
        "SELECT MAX(CAST(SUBSTR({}, ?1) AS INTEGER)) FROM {} \
         WHERE {} GLOB ?2 AND LENGTH({}) BETWEEN ?3 AND ?4",
        column_name("id"),
        sheet_table(sheet_name),
        column_name("id"),
        column_name("id"),
    );
    let digit_start = prefix.len() + 1;
    let glob = format!("{}[0-9]*", prefix);
    let min_len = prefix.len() + 1;
    let max_len = prefix.len() + 4;
    let max: Option<u32> = conn
        .query_row(
            &sql,
            params![digit_start, &glob, min_len, max_len],
            |row| row.get(0),
        )
        .map_err(|e| format!("计算「{}」最大序号失败: {}", sheet_name, e))?;
    Ok(max.unwrap_or(0))
}

/// 插入一行（INSERT OR REPLACE：同 id 覆盖）。
pub fn insert_row(
    conn: &Connection,
    sheet_name: &str,
    row: &HashMap<String, String>,
) -> Result<(), String> {
    let keys = column_keys(sheet_name);
    let columns: Vec<String> = keys.iter().map(|key| column_name(key)).collect();
    let placeholders: Vec<String> = (1..=keys.len()).map(|i| format!("?{}", i)).collect();
    let sql = format!(
        "INSERT OR REPLACE INTO {} ({}) VALUES ({})",
        sheet_table(sheet_name),
        columns.join(", "),
        placeholders.join(", ")
    );
    let values: Vec<Option<String>> = keys
        .iter()
        .map(|key| row.get(*key).cloned().filter(|v| !v.is_empty()))
        .collect();
    let mut stmt = conn
        .prepare(&sql)
        .map_err(|e| format!("写入「{}」失败: {}", sheet_name, e))?;
    let params_ref: Vec<&dyn rusqlite::ToSql> = values
        .iter()
        .map(|value| match value {
            Some(text) => text as &dyn rusqlite::ToSql,
            None => &rusqlite::types::Null as &dyn rusqlite::ToSql,
        })
        .collect();
    stmt.execute(params_ref.as_slice())
        .map_err(|e| format!("写入「{}」失败: {}", sheet_name, e))?;
    Ok(())
}

/// 严格插入一行（新增场景）：若本地已存在同 id 则报错，不覆盖旧数据。
/// 编辑/同步替换/库存重算等场景仍使用 insert_row（覆盖语义）。
pub fn insert_row_strict(
    conn: &Connection,
    sheet_name: &str,
    row: &HashMap<String, String>,
) -> Result<(), String> {
    if let Some(id) = row.get("id").filter(|v| !v.is_empty()) {
        let sql = format!(
            "SELECT COUNT(*) FROM {} WHERE {} = ?1",
            sheet_table(sheet_name),
            column_name("id")
        );
        let count: i64 = conn
            .query_row(&sql, params![id], |r| r.get(0))
            .map_err(|e| format!("查重「{}」失败: {}", sheet_name, e))?;
        if count > 0 {
            return Err(format!("「{}」中已存在相同 ID：{}，请刷新后重试", sheet_name, id));
        }
    }
    insert_row(conn, sheet_name, row)
}

pub fn delete_row(conn: &Connection, sheet_name: &str, id: &str) -> Result<bool, String> {
    let sql = format!(
        "DELETE FROM {} WHERE {} = ?1",
        sheet_table(sheet_name),
        column_name("id")
    );
    let affected = conn
        .execute(&sql, params![id])
        .map_err(|e| format!("删除「{}」失败: {}", sheet_name, e))?;
    Ok(affected > 0)
}

/// 按指定列删除行（用于重建关联等场景）。返回删除行数。
pub fn delete_where(
    conn: &Connection,
    sheet_name: &str,
    column: &str,
    value: &str,
) -> Result<usize, String> {
    let sql = format!(
        "DELETE FROM {} WHERE {} = ?1",
        sheet_table(sheet_name),
        column_name(column)
    );
    let affected = conn
        .execute(&sql, params![value])
        .map_err(|e| format!("删除「{}」失败: {}", sheet_name, e))?;
    Ok(affected)
}

/// 增量合并：按 id 覆盖插入（INSERT OR REPLACE），用于增量同步 upsert 云端变更行。
pub fn upsert_rows(
    conn: &mut Connection,
    sheet_name: &str,
    rows: &[HashMap<String, String>],
) -> Result<(), String> {
    let tx = conn
        .transaction()
        .map_err(|e| format!("开启事务失败: {}", e))?;
    for row in rows {
        insert_row(&tx, sheet_name, row)?;
    }
    tx.commit()
        .map_err(|e| format!("提交「{}」增量合并失败: {}", sheet_name, e))?;
    Ok(())
}

/// 统计本地某表行数（同步一致性校验用：与云端有效行数比较，判断本地是否缺行）。
pub fn count_rows(conn: &Connection, sheet_name: &str) -> Result<u64, String> {
    let sql = format!("SELECT COUNT(*) FROM {}", sheet_table(sheet_name));
    conn.query_row(&sql, [], |row| row.get::<_, i64>(0))
        .map(|n| n.max(0) as u64)
        .map_err(|e| format!("统计「{}」本地行数失败: {}", sheet_name, e))
}

/// 应用云端墓碑（tombstone）：删除本地这些主键的行（云端已标记废弃）。
///
/// 与旧的「id 对账」有本质区别：删除依据是**云端明确给出的 deleted_at 标记**，
/// 而不是「云端 id 集合里没有这个 id」的推断。后者在云端 id 列表不完整时
/// 会误删真实数据（历史事故），前者不会 —— 只有云端确实废弃过的行才会被删掉。
/// `key_col` 为表主键列名（含 id 表为 "id"，无 id 的库存汇总表为各自业务主键列）。
pub fn delete_rows_by_key(
    conn: &mut Connection,
    sheet_name: &str,
    key_col: &str,
    keys: &[String],
) -> Result<usize, String> {
    if keys.is_empty() {
        return Ok(0);
    }
    let sql = format!(
        "DELETE FROM {} WHERE {} = ?1",
        sheet_table(sheet_name),
        column_name(key_col)
    );
    let tx = conn
        .transaction()
        .map_err(|e| format!("开启事务失败: {}", e))?;
    let mut removed = 0usize;
    for key in keys {
        let affected = tx
            .execute(&sql, params![key])
            .map_err(|e| format!("删除「{}」墓碑行失败: {}", sheet_name, e))?;
        removed += affected;
    }
    tx.commit()
        .map_err(|e| format!("提交「{}」墓碑应用失败: {}", sheet_name, e))?;
    Ok(removed)
}

/// 统计本地「云端 id 集合里没有」的行（**只报告，绝不删除**）。
///
/// 历史教训：这里曾是 prune_absent_ids —— 直接删掉这些行，依据是「云端没有该 id」。
/// 但在云端软删落地之前，物理删除会让「云端已删」与「云端 id 列表不完整（分页中断 /
/// RLS 静默过滤 / 表名映射异常）」完全同形，该函数因此会把大量真实数据当孤儿误删，
/// 且不可逆。现在云端改为标记废弃（deleted_at），已删行的 id 恒在云端集合内，
/// 「本地有、云端无」只可能是本地新增/待推送，**不构成删除依据**。
/// 保留本函数仅用于向用户如实报告差异，返回 (数量, 前若干 id 样例)。
pub fn report_absent_ids(
    conn: &Connection,
    sheet_name: &str,
    cloud_ids: &HashSet<String>,
    protected: &HashSet<String>,
) -> Result<(usize, Vec<String>), String> {
    let keys = column_keys(sheet_name);
    if !keys.contains(&"id") {
        return Ok((0, Vec::new()));
    }
    let local_ids: Vec<String> = {
        let sql = format!("SELECT {} FROM {}", column_name("id"), sheet_table(sheet_name));
        let mut stmt = conn
            .prepare(&sql)
            .map_err(|e| format!("读取「{}」id 集合失败: {}", sheet_name, e))?;
        let rows = stmt
            .query_map([], |row| row.get::<_, String>(0))
            .map_err(|e| format!("读取「{}」id 集合失败: {}", sheet_name, e))?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r.map_err(|e| format!("解析「{}」id 失败: {}", sheet_name, e))?);
        }
        out
    };
    let absent: Vec<String> = local_ids
        .into_iter()
        .filter(|id| !cloud_ids.contains(id) && !protected.contains(id))
        .collect();
    let sample = absent.iter().take(5).cloned().collect();
    Ok((absent.len(), sample))
}

/// 整表替换（独立事务）。
pub fn replace_all(
    conn: &mut Connection,
    sheet_name: &str,
    rows: &[HashMap<String, String>],
) -> Result<(), String> {
    let tx = conn
        .transaction()
        .map_err(|e| format!("开启事务失败: {}", e))?;
    replace_all_in_tx(&tx, sheet_name, rows)?;
    tx.commit()
        .map_err(|e| format!("提交「{}」替换失败: {}", sheet_name, e))?;
    Ok(())
}

/// 整表替换（调用方已处于事务中，用于一次导入多个表）。
pub fn replace_all_in_tx(
    conn: &Connection,
    sheet_name: &str,
    rows: &[HashMap<String, String>],
) -> Result<(), String> {
    let sql = format!("DELETE FROM {}", sheet_table(sheet_name));
    conn.execute(&sql, [])
        .map_err(|e| format!("清空「{}」失败: {}", sheet_name, e))?;
    for row in rows {
        insert_row(conn, sheet_name, row)?;
    }
    Ok(())
}

/// 校验数据库：可打开、快速完整性检查通过且全部业务表存在。
pub fn validate_db(db_path: &str) -> Result<(), String> {
    let conn = connect(db_path)?;
    let quick_check: String = conn
        .query_row("PRAGMA quick_check", [], |row| row.get(0))
        .map_err(|e| format!("执行数据库快速完整性检查失败「{}」: {}", db_path, e))?;
    if quick_check != "ok" {
        return Err(format!(
            "数据库快速完整性检查失败「{}」: {}",
            db_path, quick_check
        ));
    }
    for &(sheet_name, _) in excel::SHEETS {
        let sql = format!("SELECT name FROM sqlite_master WHERE type='table' AND name=?1");
        let exists: Option<String> = conn
            .query_row(&sql, params![sheet_name], |row| row.get(0))
            .optional()
            .map_err(|e| format!("校验数据库失败「{}」: {}", db_path, e))?;
        if exists.is_none() {
            return Err(format!("数据库缺少业务表「{}」", sheet_name));
        }
    }
    Ok(())
}

/// 计算稳定的业务内容 SHA-256：只包含 schema 版本、表名、列名和按稳定顺序排列的值，
/// 不依赖 SQLite 页布局，因此应用反复启动/退出不会产生虚假“数据变化”。
pub fn content_sha256(db_path: &str) -> Result<String, String> {
    let conn = connect(db_path)?;
    let mut hasher = Sha256::new();
    hasher.update(b"mold-management-db-content-v1\0");
    hasher.update(SCHEMA_VERSION.as_bytes());
    hasher.update([0]);

    for &(sheet_name, columns) in excel::SHEETS {
        hasher.update(sheet_name.as_bytes());
        hasher.update([0]);
        let keys: Vec<&str> = columns.iter().map(|&(_, key)| key).collect();
        for key in &keys {
            hasher.update(key.as_bytes());
            hasher.update([0]);
        }

        let order_by = if keys.contains(&"id") {
            column_name("id")
        } else {
            "rowid".to_string()
        };
        let sql = format!(
            "SELECT * FROM {} ORDER BY {}",
            sheet_table(sheet_name),
            order_by
        );
        let mut stmt = conn
            .prepare(&sql)
            .map_err(|e| format!("准备内容指纹查询失败「{}」: {}", sheet_name, e))?;
        let rows = stmt
            .query_map([], |row| {
                let mut values = Vec::with_capacity(keys.len());
                for index in 0..keys.len() {
                    let value: Option<String> = row.get(index)?;
                    values.push(value);
                }
                Ok(values)
            })
            .map_err(|e| format!("读取内容指纹数据失败「{}」: {}", sheet_name, e))?;
        for row in rows {
            for value in
                row.map_err(|e| format!("解析内容指纹数据失败「{}」: {}", sheet_name, e))?
            {
                match value {
                    Some(value) => {
                        hasher.update(b"V");
                        hasher.update((value.len() as u64).to_le_bytes());
                        hasher.update(value.as_bytes());
                    }
                    None => hasher.update(b"N"),
                }
            }
            hasher.update([0xff]);
        }
        hasher.update([0xfe]);
    }
    Ok(format!("{:x}", hasher.finalize()))
}

/// 读取 meta 键值（不存在返回 None）。
pub fn meta_get(conn: &Connection, key: &str) -> Result<Option<String>, String> {
    let sql = "SELECT value FROM meta WHERE key = ?1";
    conn.query_row(sql, params![key], |row| row.get(0))
        .optional()
        .map_err(|e| format!("读取元数据「{}」失败: {}", key, e))
}

/// 写入 meta 键值。
pub fn meta_set(conn: &Connection, key: &str, value: &str) -> Result<(), String> {
    conn.execute(
        "INSERT OR REPLACE INTO meta (key, value) VALUES (?1, ?2)",
        params![key, value],
    )
    .map(|_| ())
    .map_err(|e| format!("写入元数据「{}」失败: {}", key, e))
}

/// 删除 meta 键；键不存在时同样视为成功。
pub fn meta_remove(conn: &Connection, key: &str) -> Result<(), String> {
    conn.execute("DELETE FROM meta WHERE key = ?1", params![key])
        .map(|_| ())
        .map_err(|e| format!("删除元数据「{}」失败: {}", key, e))
}

/// 收敛 WAL 文件：执行 TRUNCATE checkpoint，把 WAL 合并回主库并清空 -wal 文件。
/// 在备份、快照、上传等可能复制/移动主库文件前调用，避免 -wal 残留数据丢失
/// 及 WAL 长期无限膨胀。失败不影响主流程（仅记录告警）。
pub fn wal_checkpoint(db_path: &str) {
    if !Path::new(db_path).is_file() {
        return;
    }
    if let Ok(conn) = connect(db_path) {
        let _ = conn.execute_batch("PRAGMA wal_checkpoint(TRUNCATE);");
    }
}

/// 为 WAL 模式数据库创建独立、一致的 SQLite 快照。
pub fn create_snapshot(db_path: &str) -> Result<PathBuf, String> {
    let source = Path::new(db_path);
    if !source.is_file() {
        return Err(format!("数据文件不存在「{}」", source.display()));
    }
    // 先收敛 WAL：快照是独立完整副本，合并 WAL 避免快照遗漏未落盘数据、
    // 同时压缩主库文件的 -wal 体积。
    wal_checkpoint(db_path);
    let snapshot = crate::storage::temporary_path(source, "snapshot.db")?;
    let conn = connect(db_path)?;
    let escaped = snapshot.to_string_lossy().replace('\'', "''");
    if let Err(error) = conn.execute_batch(&format!("VACUUM INTO '{}';", escaped)) {
        let _ = std::fs::remove_file(&snapshot);
        return Err(format!(
            "创建数据库一致性快照失败「{}」: {}",
            snapshot.display(),
            error
        ));
    }
    drop(conn);
    crate::storage::sync_file(&snapshot)?;
    validate_db(&snapshot.to_string_lossy())?;
    Ok(snapshot)
}

/// 确保某数据库文件具备当前 schema（建缺失表 + 列迁移 + 数据迁移）。用于旧数据包/旧备份/旧数据文件在
/// validate_db 之前自动升级（validate_db 要求所有 SHEETS 表存在）。
pub fn ensure_schema_file(db_path: &str) -> Result<(), String> {
    let conn = connect(db_path)?;
    // 只对「已含至少一张业务表」的库做补表/迁移；任意 SQLite 文件不应被当成数据文件初始化。
    let mut has_business_table = false;
    for &(sheet_name, _) in excel::SHEETS {
        let exists: Option<String> = conn
            .query_row(
                "SELECT name FROM sqlite_master WHERE type='table' AND name=?1",
                params![sheet_name],
                |row| row.get(0),
            )
            .optional()
            .map_err(|e| format!("校验数据文件失败「{}」: {}", db_path, e))?;
        if exists.is_some() {
            has_business_table = true;
            break;
        }
    }
    if !has_business_table {
        return Err(format!("「{}」不是本系统的数据文件（缺少业务表）", db_path));
    }
    init_schema(&conn)
}

/// 从旧 Excel 一次性迁移全部表数据到数据库（仅当数据库尚无数据时执行）。
pub fn migrate_from_xlsx(conn: &Connection, xlsx_path: &str) -> Result<(), String> {
    if !Path::new(xlsx_path).is_file() {
        return Ok(());
    }
    // 以“是否有数据行”判断迁移条件：init_schema 会预先建表，不能用表数量判断。
    for &(sheet_name, _) in excel::SHEETS {
        let count: i64 = conn
            .query_row(
                &format!("SELECT COUNT(*) FROM {}", sheet_table(sheet_name)),
                [],
                |row| row.get(0),
            )
            .map_err(|e| format!("检查「{}」数据失败: {}", sheet_name, e))?;
        if count > 0 {
            return Ok(()); // 库中已有数据，不重复迁移
        }
    }
    for &(sheet_name, _) in excel::SHEETS {
        let items = excel::read_xlsx_all(xlsx_path, sheet_name)?;
        for row in items {
            // 跳过与已迁移记录重复的 id（保留先迁移的一条），避免历史重复数据再次进入。
            let id = row.get("id").cloned().unwrap_or_default();
            if !id.is_empty() {
                let exists: bool = conn
                    .query_row(
                        &format!(
                            "SELECT EXISTS(SELECT 1 FROM {} WHERE {} = ?1)",
                            sheet_table(sheet_name),
                            column_name("id")
                        ),
                        params![&id],
                        |row| row.get(0),
                    )
                    .unwrap_or(false);
                if exists {
                    continue;
                }
            }
            insert_row(conn, sheet_name, &row)?;
        }
    }
    Ok(())
}

/// 迁移旧时间戳 ID（前缀+14位数字，如 CT260809070410474）为序号 ID（前缀+4位，如 CT0001）。
/// 新序号从表内现有最大序号之后连续分配；无 id 列的表（库存汇总等）自动跳过。
pub fn migrate_legacy_ids(conn: &Connection) -> Result<usize, String> {
    let mut migrated = 0usize;
    for &(sheet_name, _) in excel::SHEETS {
        let prefix = excel::get_sheet_prefix(sheet_name);
        if prefix == "ID" {
            continue;
        }
        let Ok(rows) = get_all(conn, sheet_name) else {
            continue; // 无 id 列的表（库存汇总）get_all 失败，跳过
        };
        // 旧格式：前缀 + 5 位及以上纯数字（时间戳）
        let mut old_ids: Vec<String> = rows
            .iter()
            .filter_map(|row| row.get("id").cloned())
            .filter(|id| {
                let Some(rest) = id.strip_prefix(prefix) else {
                    return false;
                };
                rest.len() >= 5 && rest.chars().all(|c| c.is_ascii_digit())
            })
            .collect();
        if old_ids.is_empty() {
            continue;
        }
        old_ids.sort();
        // 表内现有最大序号（前缀 + 1~4 位数字）
        let max_seq = rows
            .iter()
            .filter_map(|row| row.get("id").cloned())
            .filter_map(|id| id.strip_prefix(prefix).map(|rest| rest.to_string()))
            .filter(|rest| !rest.is_empty() && rest.len() <= 4 && rest.chars().all(|c| c.is_ascii_digit()))
            .filter_map(|rest| rest.parse::<u32>().ok())
            .max()
            .unwrap_or(0);
        for (index, old_id) in old_ids.iter().enumerate() {
            let new_id = format!("{}{:04}", prefix, max_seq + 1 + index as u32);
            let sql = format!(
                "UPDATE {} SET {} = ?1 WHERE {} = ?2",
                sheet_table(sheet_name),
                column_name("id"),
                column_name("id")
            );
            conn.execute(&sql, params![new_id, old_id])
                .map_err(|e| format!("迁移「{}」ID 失败: {}", sheet_name, e))?;
            migrated += 1;
        }
    }
    Ok(migrated)
}

#[cfg(test)]
mod tests {
    use super::*;
    use uuid::Uuid;

    fn temp_db_path(tag: &str) -> String {
        std::env::temp_dir()
            .join(format!(
                "mold-db-fingerprint-{}-{}.db",
                tag,
                Uuid::new_v4().simple()
            ))
            .to_string_lossy()
            .to_string()
    }

    fn create_screw_rows(db_path: &str, rows: &[(&str, &str)]) -> Result<(), String> {
        let conn = connect(db_path)?;
        init_schema(&conn)?;
        for (id, name) in rows {
            conn.execute(
                "INSERT INTO \"螺丝规格表\" (id, name, headType, \
                 punch, threadType, die, headSize, headHeight, length, threadDiameter, \
                 shankLength, wireMaterial) \
                 VALUES (?1, ?2, '', '', '', '', '', '', '', '', '', '')",
                params![id, name],
            )
            .map_err(|e| format!("插入测试数据失败: {}", e))?;
        }
        drop(conn);
        Ok(())
    }

    /// 非本系统的 SQLite（无任何业务表）不应被 ensure_schema_file 初始化成数据文件。
    #[test]
    fn ensure_schema_file_rejects_foreign_database() {
        let path = temp_db_path("foreign");
        let conn = connect(&path).unwrap();
        conn.execute("CREATE TABLE unrelated (id TEXT)", []).unwrap();
        drop(conn);
        assert!(ensure_schema_file(&path).is_err());
        let _ = std::fs::remove_file(&path);
    }

    /// 旧库迁移：螺丝规格表上的客户/编号/电镀/备注 → 螺丝客户编号表（一规格多客户编号），且幂等。
    #[test]
    fn migrate_legacy_customer_fields_into_screw_customer_codes() {
        let path = temp_db_path("migrate_codes");
        {
            let conn = connect(&path).unwrap();
            // 模拟旧库：螺丝规格表带旧客户列（新 SHEETS 已不含这些列）。
            conn.execute_batch(
                "CREATE TABLE \"螺丝规格表\" (id TEXT, customer TEXT, externalId TEXT, customerInventoryCode TEXT, name TEXT, headType TEXT, punch TEXT, threadType TEXT, die TEXT, headSize TEXT, headHeight TEXT, length TEXT, threadDiameter TEXT, shankLength TEXT, wireMaterial TEXT, plating TEXT, remark TEXT);",
            )
            .unwrap();
            conn.execute(
                "INSERT INTO \"螺丝规格表\" (id, customer, externalId, customerInventoryCode, name, headType, plating, remark) VALUES ('LS0001','客户A','EXT-1','INV-1','M3x8','盘头','镀锌','备注1')",
                [],
            )
            .unwrap();
            init_schema(&conn).unwrap();
        }
        let conn = connect(&path).unwrap();
        let codes = get_all(&conn, "螺丝客户编号表").unwrap();
        assert_eq!(codes.len(), 1);
        assert_eq!(codes[0].get("id").map(String::as_str), Some("KH0001"));
        assert_eq!(codes[0].get("screwSpecId").map(String::as_str), Some("LS0001"));
        assert_eq!(codes[0].get("customer").map(String::as_str), Some("客户A"));
        assert_eq!(codes[0].get("externalId").map(String::as_str), Some("EXT-1"));
        assert_eq!(codes[0].get("customerInventoryCode").map(String::as_str), Some("INV-1"));
        assert_eq!(codes[0].get("plating").map(String::as_str), Some("镀锌"));
        // 备注属于螺丝规格本身：迁移后回填到规格表，客户编号里不再有备注
        let spec = get_by_id(&conn, "螺丝规格表", "LS0001").unwrap().unwrap();
        assert_eq!(spec.get("name").map(String::as_str), Some("M3x8"));
        assert_eq!(spec.get("remark").map(String::as_str), Some("备注1"));
        // 幂等：再次 init_schema 不应重复生成编号
        init_schema(&conn).unwrap();
        assert_eq!(get_all(&conn, "螺丝客户编号表").unwrap().len(), 1);
        drop(conn);
        let _ = std::fs::remove_file(&path);
    }

    /// 旧库空客户字段不生成编号行。
    #[test]
    fn migrate_legacy_empty_customer_fields_creates_no_code() {
        let path = temp_db_path("migrate_codes_empty");
        {
            let conn = connect(&path).unwrap();
            conn.execute_batch(
                "CREATE TABLE \"螺丝规格表\" (id TEXT, customer TEXT, externalId TEXT, customerInventoryCode TEXT, name TEXT, headType TEXT, punch TEXT, threadType TEXT, die TEXT, headSize TEXT, headHeight TEXT, length TEXT, threadDiameter TEXT, shankLength TEXT, wireMaterial TEXT, plating TEXT, remark TEXT);",
            )
            .unwrap();
            conn.execute(
                "INSERT INTO \"螺丝规格表\" (id, customer, externalId, customerInventoryCode, name, headType, plating, remark) VALUES ('LS0001','','','','M3x8','盘头','','')",
                [],
            )
            .unwrap();
            init_schema(&conn).unwrap();
        }
        let conn = connect(&path).unwrap();
        assert!(get_all(&conn, "螺丝客户编号表").unwrap().is_empty());
        drop(conn);
        let _ = std::fs::remove_file(&path);
    }

    /// 删除螺丝规格会级联删除其客户编号。
    #[test]
    fn deleting_screw_spec_cascades_customer_codes() {
        let path = temp_db_path("cascade_codes");
        let conn = connect(&path).unwrap();
        init_schema(&conn).unwrap();
        let mut spec = HashMap::new();
        spec.insert("id".to_string(), "LS0001".to_string());
        spec.insert("name".to_string(), "M3x8".to_string());
        insert_row(&conn, "螺丝规格表", &spec).unwrap();
        let mut code = HashMap::new();
        code.insert("id".to_string(), "KH0001".to_string());
        code.insert("screwSpecId".to_string(), "LS0001".to_string());
        code.insert("customer".to_string(), "客户A".to_string());
        insert_row(&conn, "螺丝客户编号表", &code).unwrap();
        drop(conn);
        assert!(crate::excel::delete_row_cascade(&path, "螺丝规格表", "LS0001").unwrap());
        let conn = connect(&path).unwrap();
        assert!(get_all(&conn, "螺丝客户编号表").unwrap().is_empty());
        drop(conn);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn content_fingerprint_is_stable_across_physical_rebuilds() {
        let path_a = temp_db_path("a");
        let path_b = temp_db_path("b");
        let rows = [("S1", "M3x8 自攻"), ("S2", "M4x10 机牙")];
        create_screw_rows(&path_a, &rows).unwrap();
        create_screw_rows(&path_b, &rows).unwrap();
        assert_eq!(
            content_sha256(&path_a).unwrap(),
            content_sha256(&path_b).unwrap()
        );
        let _ = std::fs::remove_file(&path_a);
        let _ = std::fs::remove_file(&path_b);
    }

    #[test]
    fn content_fingerprint_ignores_insert_order_for_id_keyed_tables() {
        let path_a = temp_db_path("a");
        let path_b = temp_db_path("b");
        create_screw_rows(&path_a, &[("S1", "A"), ("S2", "B")]).unwrap();
        create_screw_rows(&path_b, &[("S2", "B"), ("S1", "A")]).unwrap();
        assert_eq!(
            content_sha256(&path_a).unwrap(),
            content_sha256(&path_b).unwrap()
        );
        let _ = std::fs::remove_file(&path_a);
        let _ = std::fs::remove_file(&path_b);
    }

    #[test]
    fn content_fingerprint_changes_when_business_data_changes() {
        let path = temp_db_path("c");
        create_screw_rows(&path, &[("S1", "A")]).unwrap();
        let before = content_sha256(&path).unwrap();
        let conn = connect(&path).unwrap();
        conn.execute("UPDATE \"螺丝规格表\" SET name = 'B' WHERE id = 'S1'", [])
            .unwrap();
        drop(conn);
        let after = content_sha256(&path).unwrap();
        assert_ne!(before, after);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn get_by_id_uses_index_and_returns_matching_row() {
        let path = temp_db_path("by_id");
        create_screw_rows(&path, &[("LS0001", "M3x8"), ("LS0002", "M4x10")]).unwrap();
        let conn = connect(&path).unwrap();
        let row = get_by_id(&conn, "螺丝规格表", "LS0002")
            .unwrap()
            .expect("应能按 id 找到行");
        assert_eq!(row.get("name").map(String::as_str), Some("M4x10"));
        assert!(get_by_id(&conn, "螺丝规格表", "LS9999").unwrap().is_none());
        drop(conn);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn max_sequential_id_handles_1_to_4_digit_suffixes() {
        let path = temp_db_path("max_seq");
        let conn = connect(&path).unwrap();
        init_schema(&conn).unwrap();
        // 混合 1~4 位数字 ID（历史格式）+ 非纯数字 ID（应被忽略）
        for id in ["CT1", "CT0002", "CT012", "CT0033", "CTABC"] {
            conn.execute(
                "INSERT OR REPLACE INTO \"冲头信息表\" (id, name, spec, material) VALUES (?1, '', '', '')",
                params![id],
            )
            .unwrap();
        }
        assert_eq!(max_sequential_id(&conn, "冲头信息表", "CT").unwrap(), 33);
        assert_eq!(max_sequential_id(&conn, "冲头信息表", "LS").unwrap(), 0);
        drop(conn);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn meta_get_set_roundtrip() {
        let path = temp_db_path("meta");
        let conn = connect(&path).unwrap();
        init_schema(&conn).unwrap();
        assert!(meta_get(&conn, "last_sync_at").unwrap().is_none());
        meta_set(&conn, "last_sync_at", "2026-08-16T10:00:00Z").unwrap();
        assert_eq!(
            meta_get(&conn, "last_sync_at").unwrap().as_deref(),
            Some("2026-08-16T10:00:00Z")
        );
        // 覆盖写入
        meta_set(&conn, "last_sync_at", "2026-08-16T11:00:00Z").unwrap();
        assert_eq!(
            meta_get(&conn, "last_sync_at").unwrap().as_deref(),
            Some("2026-08-16T11:00:00Z")
        );
        meta_remove(&conn, "last_sync_at").unwrap();
        assert!(meta_get(&conn, "last_sync_at").unwrap().is_none());
        drop(conn);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn upsert_rows_inserts_and_replaces_by_id() {
        let path = temp_db_path("upsert");
        let mut conn = connect(&path).unwrap();
        init_schema(&conn).unwrap();
        let mut row = HashMap::new();
        row.insert("id".to_string(), "LS0001".to_string());
        row.insert("name".to_string(), "M3x8".to_string());
        upsert_rows(&mut conn, "螺丝规格表", &[row.clone()]).unwrap();
        // 同名 id 新值覆盖（增量同步 upsert 语义）
        row.insert("name".to_string(), "M3x10".to_string());
        upsert_rows(&mut conn, "螺丝规格表", &[row]).unwrap();
        let all = get_all(&conn, "螺丝规格表").unwrap();
        assert_eq!(all.len(), 1);
        assert_eq!(all[0].get("name").map(String::as_str), Some("M3x10"));
        drop(conn);
        let _ = std::fs::remove_file(&path);
    }

    /// 回归：孤儿行只报告不删除（历史事故 —— 曾据此误删大量真实数据）。
    #[test]
    fn report_absent_ids_reports_without_deleting() {
        let path = temp_db_path("report_absent");
        let mut conn = connect(&path).unwrap();
        init_schema(&conn).unwrap();
        for id in ["LS0001", "LS0002", "LS0003"] {
            let mut row = HashMap::new();
            row.insert("id".to_string(), id.to_string());
            row.insert("name".to_string(), format!("N{}", id));
            insert_row(&conn, "螺丝规格表", &row).unwrap();
        }
        // 云端 id 集合缺 LS0002（可能是云端已删，也可能是 id 列表不完整）
        let cloud: HashSet<String> = ["LS0001", "LS0003"].iter().map(|s| s.to_string()).collect();
        let (count, sample) =
            report_absent_ids(&conn, "螺丝规格表", &cloud, &Default::default()).unwrap();
        assert_eq!(count, 1);
        assert_eq!(sample, vec!["LS0002".to_string()]);
        // 关键：本地一行都不能少
        let all = get_all(&conn, "螺丝规格表").unwrap();
        assert_eq!(all.len(), 3);
        drop(conn);
        let _ = std::fs::remove_file(&path);
    }

    /// 墓碑应用：只删除云端明确标记废弃的行。
    #[test]
    fn delete_rows_by_key_removes_only_given_keys() {
        let path = temp_db_path("tombstone");
        let mut conn = connect(&path).unwrap();
        init_schema(&conn).unwrap();
        for id in ["LS0001", "LS0002", "LS0003"] {
            let mut row = HashMap::new();
            row.insert("id".to_string(), id.to_string());
            row.insert("name".to_string(), format!("N{}", id));
            insert_row(&conn, "螺丝规格表", &row).unwrap();
        }
        let removed = delete_rows_by_key(
            &mut conn,
            "螺丝规格表",
            "id",
            &["LS0002".to_string(), "LS9999".to_string()],
        )
        .unwrap();
        assert_eq!(removed, 1); // LS9999 本地不存在，不计入
        let all = get_all(&conn, "螺丝规格表").unwrap();
        assert_eq!(all.len(), 2);
        assert!(all.iter().all(|r| r.get("id").map(String::as_str) != Some("LS0002")));
        assert_eq!(count_rows(&conn, "螺丝规格表").unwrap(), 2);
        drop(conn);
        let _ = std::fs::remove_file(&path);
    }
}
