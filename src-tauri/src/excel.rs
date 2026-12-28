use crate::db;
use crate::log;
use rusqlite::Connection;
use calamine::{open_workbook_auto, Data, Reader};
use rust_xlsxwriter::{Format, FormatAlign, FormatBorder, Image, Workbook};
use std::collections::HashMap;
use std::path::Path;
use std::sync::{Mutex, MutexGuard};

// 全量业务表导出列定义（单一真源在 core/excel_export.rs，与 Web WASM 共用，
// 保证两端导出的 Excel 表头/顺序完全一致）。
pub use mold_core::excel_export::SHEETS;
// Excel 导入识别结果（单一真源在 core/excel_import.rs，与 Web WASM 共用）。
pub use mold_core::excel_import::ExcelSheetInfo;

/// 包装箱标签输入（一行 = 一组标签数据，每组在 A4 上排 2 个）
#[derive(Debug, Clone, serde::Deserialize)]
pub struct BoxLabelInput {
    pub company_code: String,
    pub company_name: String,
    pub rows: Vec<BoxLabelRow>,
}

#[derive(Debug, Clone, serde::Deserialize)]
pub struct BoxLabelRow {
    /// 仓库号/品号（也用于二维码）
    pub repo_no: String,
    /// 名称及规格
    pub name_spec: String,
    /// 生产批号 / 出货时间（YYYYMMDD）
    pub batch_no: String,
    /// 最小包装数量
    pub min_pack_qty: u32,
    /// 内包装数
    pub inner_pack_qty: u32,
    /// 内包装单位（袋/盒，默认袋）
    #[serde(default = "default_inner_pack_unit")]
    pub inner_pack_unit: String,
    /// 包装数量（每箱）
    pub pack_qty: u32,
}

fn default_inner_pack_unit() -> String {
    "袋".to_string()
}

/// 全局 Excel 文件访问锁：桌面命令并发执行时，同一时刻只允许一个命令持有
/// mold-data.xlsx 的文件句柄，避免“读取句柄未释放时原子替换”被自身阻塞。
static EXCEL_IO_LOCK: Mutex<()> = Mutex::new(());

fn lock_excel() -> Result<MutexGuard<'static, ()>, String> {
    EXCEL_IO_LOCK
        .lock()
        .map_err(|error| format!("获取数据文件访问锁失败: {}", error))
}



fn get_column_keys(sheet_name: &str) -> Vec<&'static str> {
    for &(name, cols) in SHEETS {
        if name == sheet_name {
            return cols.iter().map(|&(_, key)| key).collect();
        }
    }
    vec![]
}

fn cell_to_string(cell: &Data) -> String {
    match cell {
        Data::String(s) => s.clone(),
        Data::Float(f) => {
            if *f == (*f as i64) as f64 {
                format!("{}", *f as i64)
            } else {
                format!("{}", f)
            }
        }
        Data::Int(i) => format!("{}", i),
        Data::Bool(b) => {
            if *b {
                "true".to_string()
            } else {
                "false".to_string()
            }
        }
        Data::Empty => String::new(),
        Data::Error(e) => format!("ERROR:{:?}", e),
        Data::DateTime(d) => format!("{}", d),
        Data::DateTimeIso(d) => d.clone(),
        Data::DurationIso(d) => d.clone(),
    }
}

pub fn get_sheet_prefix(sheet_name: &str) -> &'static str {
    match sheet_name {
        "螺丝规格表" => "LS",
        "螺丝客户编号表" => "KH",
        "螺丝样品图表" => "YP",
        "冲头信息表" => "CT",
        "冲头入库记录" => "CG",
        "冲头领用记录" => "CL",
        "冲头-螺丝规格关联" => "GL",
        "牙板信息表" => "YB",
        "牙板入库记录" => "YG",
        "牙板领用记录" => "YL",
        "牙板-螺丝规格关联" => "YL",
        "皮带信息表" => "PD",
        "皮带入库记录" => "PG",
        "皮带使用记录" => "PS",
        "主模具信息表" => "ZM",
        "主模具入库记录" => "ZG",
        "主模具使用记录" => "ZS",
        "主模具-线材关联" => "ZL",
        "剪刀信息表" => "JD",
        "剪刀入库记录" => "JG",
        "剪刀使用记录" => "JS",
        "剪刀-线材关联" => "JL",
        "上冲信息表" => "SC",
        "上冲入库记录" => "SG",
        "上冲使用记录" => "SS",
        "上冲-线材关联" => "SL",
        _ => "ID",
    }
}

/// 生成序号型 ID：前缀 + 4 位序号（如 CT0001）。序号 = 表内「前缀+1~4位数字」最大值 + 1。
fn generate_id(conn: &Connection, sheet_name: &str) -> String {
    let prefix = get_sheet_prefix(sheet_name);
    let max_seq = db::max_sequential_id(conn, sheet_name, prefix).unwrap_or(0);
    format!("{}{:04}", prefix, max_seq + 1)
}

/// 校验数据文件（现为 SQLite 数据库）：可打开且业务表齐全。
pub fn validate_workbook(path: &Path) -> Result<(), String> {
    let _guard = lock_excel()?;
    db::validate_db(&path.to_string_lossy())
}

/// 统计各业务表行数。
pub fn workbook_stats(path: &Path) -> Result<HashMap<String, i64>, String> {
    let _guard = lock_excel()?;
    workbook_stats_inner(path)
}

fn workbook_stats_inner(path: &Path) -> Result<HashMap<String, i64>, String> {
    let conn = db::connect(&path.to_string_lossy())?;
    let mut stats = HashMap::new();
    for &(sheet_name, _) in SHEETS {
        let count = db::get_all(&conn, sheet_name)?.len() as i64;
        stats.insert(sheet_name.to_string(), count);
    }
    Ok(stats)
}

/// 从旧版 Excel 文件读取单个工作表（一次性迁移到数据库时使用，按系统列位置读取）。
pub fn read_xlsx_all(
    xlsx_path: &str,
    sheet_name: &str,
) -> Result<Vec<HashMap<String, String>>, String> {
    if !Path::new(xlsx_path).is_file() {
        return Ok(vec![]);
    }
    let mut workbook = open_workbook_auto(xlsx_path)
        .map_err(|e| format!("打开旧数据文件失败「{}」: {}", xlsx_path, e))?;
    let range = workbook
        .worksheet_range(sheet_name)
        .map_err(|e| format!("读取工作表「{}」失败: {}", sheet_name, e))?;
    let keys = get_column_keys(sheet_name);
    let mut items = Vec::new();
    for (row_idx, row) in range.rows().enumerate() {
        if row_idx == 0 {
            continue;
        }
        let mut item = HashMap::new();
        for (col_idx, cell) in row.iter().enumerate() {
            if col_idx < keys.len() {
                item.insert(
                    keys[col_idx].to_string(),
                    normalize_value(cell_to_string(cell)),
                );
            }
        }
        items.push(item);
    }
    Ok(items)
}

/// 列出 Excel 文件中可识别的业务表（名称匹配优先，否则按表头特征识别）。
/// 解析统一走 mold_core::excel_import（与 Web WASM 同一份逻辑）。
pub fn list_excel_sheets(xlsx_path: &str) -> Result<Vec<ExcelSheetInfo>, String> {
    if !Path::new(xlsx_path).is_file() {
        return Err("所选文件不存在".to_string());
    }
    let bytes = std::fs::read(xlsx_path)
        .map_err(|e| format!("读取 Excel 文件失败「{}」: {}", xlsx_path, e))?;
    mold_core::excel_import::list_excel_sheets_from_bytes(&bytes)
}

/// 从 Excel 文件导入选中的工作表（按表头映射，事务内整表替换）。
/// 解析统一走 mold_core::excel_import（与 Web WASM 同一份逻辑），此处仅落地到本地 SQLite。
/// selections 为 (Excel 工作表名, 目标业务表名)；库存汇总表一律忽略。
pub fn import_sheets_from_xlsx(
    file_path: &str,
    xlsx_path: &str,
    selections: &[(String, String)],
) -> Result<HashMap<String, i64>, String> {
    let _guard = lock_excel()?;
    let bytes = std::fs::read(xlsx_path)
        .map_err(|e| format!("读取 Excel 文件失败「{}」: {}", xlsx_path, e))?;
    let parsed = mold_core::excel_import::parse_import_from_bytes(&bytes, selections)?;
    let mut conn = db::connect(file_path)?;
    let mut stats = HashMap::new();
    let tx = conn
        .transaction()
        .map_err(|e| format!("开启事务失败: {}", e))?;
    for (table, rows) in &parsed {
        db::replace_all_in_tx(&tx, table, rows)?;
        stats.insert(table.clone(), rows.len() as i64);
    }
    // 导入「螺丝规格表」后的两件事：
    // 1) 旧版 Excel 把客户/编号/电镀放在规格表里：有这些列的值就转成「螺丝客户编号表」行（备注是规格级字段，留在螺丝规格表）；
    // 2) 规格表被整表替换后，清理指向不存在规格的孤儿客户编号。
    if let Some(spec_rows) = parsed.get("螺丝规格表") {
        let legacy_keys = ["customer", "externalId", "customerInventoryCode", "plating"];
        let has_legacy = spec_rows.iter().any(|row| {
            legacy_keys.iter().any(|k| row.get(*k).map(|v| !v.trim().is_empty()).unwrap_or(false))
        });
        if has_legacy {
            let mut next_seq = db::max_sequential_id(&tx, "螺丝客户编号表", "KH").unwrap_or(0);
            for row in spec_rows {
                let spec_id = row.get("id").cloned().unwrap_or_default();
                if spec_id.trim().is_empty() {
                    continue;
                }
                let any_value = legacy_keys.iter().any(|k| row.get(*k).map(|v| !v.trim().is_empty()).unwrap_or(false));
                if !any_value {
                    continue;
                }
                next_seq += 1;
                let mut code_row: HashMap<String, String> = HashMap::new();
                code_row.insert("id".to_string(), format!("KH{:04}", next_seq));
                code_row.insert("screwSpecId".to_string(), spec_id);
                for key in legacy_keys {
                    if let Some(v) = row.get(key) {
                        code_row.insert(key.to_string(), v.clone());
                    }
                }
                db::insert_row(&tx, "螺丝客户编号表", &code_row)?;
            }
        }
        // 清理孤儿客户编号
        tx.execute(
            "DELETE FROM \"螺丝客户编号表\" WHERE screwSpecId NOT IN (SELECT id FROM \"螺丝规格表\")",
            [],
        )
        .map_err(|e| format!("清理孤儿客户编号失败: {}", e))?;
        // 清理孤儿样品图（规格被整表替换后不再有归属）
        tx.execute(
            "DELETE FROM \"螺丝样品图表\" WHERE screwSpecId NOT IN (SELECT id FROM \"螺丝规格表\")",
            [],
        )
        .map_err(|e| format!("清理孤儿样品图失败: {}", e))?;
    }
    tx.commit().map_err(|e| format!("提交导入失败: {}", e))?;
    if !stats.is_empty() {
        let detail = stats
            .iter()
            .map(|(table, count)| format!("{} {} 条", table, count))
            .collect::<Vec<_>>()
            .join("；");
        let _ = log::log_operation(
            &conn,
            "导入",
            "import",
            "",
            &format!("导入 Excel：{}", detail),
        );
    }
    Ok(stats)
}

/// 清洗 JSON 数组格式的字符串，如 ["30R特"] → 30R特
fn normalize_value(val: String) -> String {
    let trimmed = val.trim();
    if trimmed.starts_with('[') && trimmed.ends_with(']') {
        if let Ok(arr) = serde_json::from_str::<Vec<String>>(trimmed) {
            return arr.join(",");
        }
    }
    val
}

fn field<'a>(record: &'a HashMap<String, String>, key: &str) -> &'a str {
    record.get(key).map(String::as_str).unwrap_or("")
}


pub fn business_unique_key(sheet_name: &str, record: &HashMap<String, String>) -> Option<String> {
    mold_core::dedup::business_unique_key(sheet_name, record)
}

fn ensure_unique_record(
    sheet_name: &str,
    candidate: &HashMap<String, String>,
    existing_rows: &[HashMap<String, String>],
    exclude_id: Option<&str>,
) -> Result<(), String> {
    let Some(candidate_key) = business_unique_key(sheet_name, candidate) else {
        return Ok(());
    };

    if let Some(existing) = existing_rows.iter().find(|row| {
        let is_current = exclude_id.is_some_and(|id| field(row, "id") == id);
        !is_current
            && business_unique_key(sheet_name, row).as_deref() == Some(candidate_key.as_str())
    }) {
        let resource = if sheet_name == "冲头信息表" {
            "冲头"
        } else {
            "牙板"
        };
        return Err(format!(
            "DUPLICATE_RECORD|{}|{}",
            resource,
            field(existing, "id")
        ));
    }

    Ok(())
}

pub fn get_all(file_path: &str, sheet_name: &str) -> Result<Vec<HashMap<String, String>>, String> {
    let _guard = lock_excel()?;
    get_all_inner(file_path, sheet_name)
}

fn get_all_inner(
    file_path: &str,
    sheet_name: &str,
) -> Result<Vec<HashMap<String, String>>, String> {
    let conn = db::connect(file_path)?;
    db::get_all(&conn, sheet_name)
}

pub fn get_by_id(
    file_path: &str,
    sheet_name: &str,
    id: &str,
) -> Result<Option<HashMap<String, String>>, String> {
    let _guard = lock_excel()?;
    let conn = db::connect(file_path)?;
    db::get_by_id(&conn, sheet_name, id)
}

/// 记录展示名：优先 name 字段，否则用 id。
fn record_display_name(row: &HashMap<String, String>) -> String {
    row.get("name")
        .filter(|v| !v.trim().is_empty())
        .cloned()
        .unwrap_or_else(|| row.get("id").cloned().unwrap_or_default())
}

pub fn add_row(
    file_path: &str,
    sheet_name: &str,
    item: &HashMap<String, String>,
) -> Result<HashMap<String, String>, String> {
    let _guard = lock_excel()?;
    add_row_inner(file_path, sheet_name, item)
}

fn add_row_inner(
    file_path: &str,
    sheet_name: &str,
    item: &HashMap<String, String>,
) -> Result<HashMap<String, String>, String> {
    let mut conn = db::connect(file_path)?;
    let mut result = item.clone();
    if result.get("id").map(|v| v.is_empty()).unwrap_or(true) || !result.contains_key("id") {
        // 纯本地：按本机数据文件内的最大序号顺延分配业务号（前缀 + 4 位序号）。
        result.insert("id".to_string(), generate_id(&conn, sheet_name));
    }
    let all_rows = db::get_all(&conn, sheet_name)?;
    ensure_unique_record(sheet_name, &result, &all_rows, None)?;
    // 业务写入与操作日志在同一事务内原子提交：任一步失败整单回滚。
    let tx = conn
        .transaction()
        .map_err(|e| format!("开启写入事务失败: {}", e))?;
    // 新增用严格插入：本地已存在同 id 则报错，不覆盖旧数据（防重复/覆盖丢失）。
    db::insert_row_strict(&tx, sheet_name, &result)?;
    let record_id = result.get("id").cloned().unwrap_or_default();
    let _ = log::log_operation(
        &tx,
        sheet_name,
        "add",
        &record_id,
        &format!("新增 {}：{}", sheet_name, record_display_name(&result)),
    );
    tx.commit().map_err(|e| format!("提交新增事务失败: {}", e))?;
    Ok(result)
}

pub fn update_row(
    file_path: &str,
    sheet_name: &str,
    id: &str,
    data: &HashMap<String, String>,
) -> Result<HashMap<String, String>, String> {
    let _guard = lock_excel()?;
    update_row_inner(file_path, sheet_name, id, data)
}

fn update_row_inner(
    file_path: &str,
    sheet_name: &str,
    id: &str,
    data: &HashMap<String, String>,
) -> Result<HashMap<String, String>, String> {
    let mut conn = db::connect(file_path)?;
    // 用索引直接取当前行，避免全表预读。
    let Some(current) = db::get_by_id(&conn, sheet_name, id)? else {
        return Err("记录未找到".to_string());
    };

    let mut candidate = current.clone();
    for (key, value) in data {
        candidate.insert(key.clone(), value.clone());
    }
    candidate.insert("id".to_string(), id.to_string());
    // 仅当业务唯一键变化时才全表查重（避免每次编辑都扫全表）。
    if business_unique_key(sheet_name, &current) != business_unique_key(sheet_name, &candidate) {
        let all_rows = db::get_all(&conn, sheet_name)?;
        ensure_unique_record(sheet_name, &candidate, &all_rows, Some(id))?;
    }

    // 业务更新与操作日志在同一事务内原子提交：任一步失败整单回滚。
    let tx = conn
        .transaction()
        .map_err(|e| format!("开启写入事务失败: {}", e))?;
    // 使用真正的 UPDATE 语义（依赖 id 唯一索引定位行），避免 INSERT OR REPLACE
    // 在表缺少唯一索引时退化为追加重复行。
    db::update_row(&tx, sheet_name, id, &candidate)?;
    let mut changes: Vec<String> = Vec::new();
    for (key, value) in data {
        if key == "id" {
            continue;
        }
        let old = current.get(key).cloned().unwrap_or_default();
        if old != *value {
            changes.push(format!(
                "{}: {}→{}",
                key,
                if old.is_empty() { "空" } else { &old },
                if value.is_empty() { "空" } else { value }
            ));
        }
    }
    let summary = if changes.is_empty() {
        format!("修改 {}：{}", sheet_name, record_display_name(&candidate))
    } else {
        format!(
            "修改 {}：{}（{}）",
            sheet_name,
            record_display_name(&candidate),
            changes.join("；")
        )
    };
    let _ = log::log_operation(&tx, sheet_name, "update", id, &summary);
    tx.commit().map_err(|e| format!("提交更新事务失败: {}", e))?;
    Ok(candidate)
}


/// 主记录删除时的级联清理目标：(关联表, 关联列)。
/// 与 records.rs 历史级联逻辑一致；螺丝规格表另需 attachments::delete_for_screw
/// （附件索引为文件存储，无法进 SQLite 事务，由调用方在删除前先行处理附件）
fn relation_cascades(sheet_name: &str) -> &'static [(&'static str, &'static str)] {
    match sheet_name {
        "螺丝规格表" => &[
            ("冲头-螺丝规格关联", "screwSpecId"),
            ("牙板-螺丝规格关联", "screwSpecId"),
            ("螺丝客户编号表", "screwSpecId"),
            ("螺丝样品图表", "screwSpecId"),
        ],
        "冲头信息表" => &[("冲头-螺丝规格关联", "punchId")],
        "牙板信息表" => &[("牙板-螺丝规格关联", "dieId")],
        "主模具信息表" => &[("主模具-线材关联", "mainMoldId")],
        "剪刀信息表" => &[("剪刀-线材关联", "scissorId")],
        "上冲信息表" => &[("上冲-线材关联", "upperPunchId")],
        _ => &[],
    }
}

/// 主记录删除时需同步清理的库存汇总孤儿行：(库存汇总表, 按键列)。
/// 库存汇总表无 id 列（系统按 <类型>ID 列重算的本地缓存），列名与 SHEETS/
/// calculate_stock 的 item_id_key 一致。库存汇总整表由库存重算覆盖。
fn stock_summary_cascade(sheet_name: &str) -> Option<(&'static str, &'static str)> {
    match sheet_name {
        "冲头信息表" => Some(("冲头库存汇总", "punchId")),
        "牙板信息表" => Some(("牙板库存汇总", "dieId")),
        "皮带信息表" => Some(("皮带库存汇总", "beltId")),
        "主模具信息表" => Some(("主模具库存汇总", "mainMoldId")),
        "剪刀信息表" => Some(("剪刀库存汇总", "scissorId")),
        "上冲信息表" => Some(("上冲库存汇总", "upperPunchId")),
        _ => None,
    }
}

/// 删除单条记录并级联清理（同一事务原子提交）：
/// 主行 + 关联表孤儿行 + 库存汇总孤儿行一次提交，任一步失败整体回滚，
/// 避免「主行已删而级联失败」的不一致中间状态。
/// 主行不存在时仍执行级联清理（修复此前重试因 deleted=false 永久跳过清理的问题）。
/// 提交成功后完成主行与被删关联行的本地级联清理。
pub fn delete_row_cascade(
    file_path: &str,
    sheet_name: &str,
    id: &str,
) -> Result<bool, String> {
    let _guard = lock_excel()?;
    let mut conn = db::connect(file_path)?;
    let existing = db::get_by_id(&conn, sheet_name, id)?;
    // 全部级联删除与操作日志在同一事务内：提交前任何一步失败都不落库。
    let tx = conn
        .transaction()
        .map_err(|e| format!("开启写入事务失败: {}", e))?;
    let deleted = db::delete_row(&tx, sheet_name, id)?;
    if deleted {
        let name = existing
            .as_ref()
            .map(record_display_name)
            .unwrap_or_else(|| id.to_string());
        let _ = log::log_operation(
            &tx,
            sheet_name,
            "delete",
            id,
            &format!("删除 {}：{}", sheet_name, name),
        );
    }
    // 级联删除关联表孤儿行（先收集待删行 id 供日志）。
    for (rel_sheet, column) in relation_cascades(sheet_name) {
        let rows: Vec<String> = db::get_all(&tx, rel_sheet)?
            .into_iter()
            .filter(|r| r.get(*column).map(|v| v == id).unwrap_or(false))
            .filter_map(|r| r.get("id").cloned())
            .collect();
        for rid in &rows {
            let _ = log::log_operation(
                &tx,
                rel_sheet,
                "delete",
                rid,
                &format!("级联删除 {}（{} = {}）", rel_sheet, column, id),
            );
        }
        db::delete_where(&tx, rel_sheet, column, id)?;
    }
    // 库存汇总孤儿行同事务清理（无 id 列的系统缓存表）。
    if let Some((stock_sheet, column)) = stock_summary_cascade(sheet_name) {
        db::delete_where(&tx, stock_sheet, column, id)?;
    }
    tx.commit().map_err(|e| format!("提交删除事务失败: {}", e))?;
    Ok(deleted)
}

/// 导出分组定义：每组包含的业务表（用于按业务拆分 Excel 导入导出）。
pub const EXPORT_GROUPS: &[(&str, &[&str])] = &[
    ("螺丝规格", &["螺丝规格表", "螺丝客户编号表"]),
    (
        "冲头",
        &[
            "冲头信息表",
            "冲头入库记录",
            "冲头领用记录",
            "冲头-螺丝规格关联",
            "冲头库存汇总",
        ],
    ),
    (
        "牙板",
        &[
            "牙板信息表",
            "牙板入库记录",
            "牙板领用记录",
            "牙板-螺丝规格关联",
            "牙板库存汇总",
        ],
    ),
    (
        "皮带",
        &["皮带信息表", "皮带入库记录", "皮带使用记录", "皮带库存汇总"],
    ),
    (
        "主模具",
        &[
            "主模具信息表",
            "主模具入库记录",
            "主模具使用记录",
            "主模具-线材关联",
            "主模具库存汇总",
        ],
    ),
    (
        "剪刀",
        &[
            "剪刀信息表",
            "剪刀入库记录",
            "剪刀使用记录",
            "剪刀-线材关联",
            "剪刀库存汇总",
        ],
    ),
    (
        "上冲",
        &[
            "上冲信息表",
            "上冲入库记录",
            "上冲使用记录",
            "上冲-线材关联",
            "上冲库存汇总",
        ],
    ),
];

/// 生成单个分组的 Excel 文件内容（该组全部业务表写入一个工作簿）。
/// 生成逻辑统一在 `mold_core::excel_export`（与 Web WASM 同一份代码），
/// 此处仅负责从本地 SQLite 读取各表行数据后转交 core 生成。
pub fn export_group_xlsx(file_path: &str, group_sheets: &[&str]) -> Result<Vec<u8>, String> {
    let _guard = lock_excel()?;
    let conn = db::connect(file_path)?;
    let mut tables: HashMap<String, Vec<HashMap<String, String>>> = HashMap::new();
    for &sheet in group_sheets {
        tables.insert(sheet.to_string(), db::get_all(&conn, sheet)?);
    }
    // 螺丝规格表冲头列依赖关联表，core 内会查这两张表。
    if group_sheets.contains(&"螺丝规格表") {
        tables.insert(
            "冲头信息表".to_string(),
            db::get_all(&conn, "冲头信息表")?,
        );
        tables.insert(
            "冲头-螺丝规格关联".to_string(),
            db::get_all(&conn, "冲头-螺丝规格关联")?,
        );
    }
    // 样品图：SQLite 里存的是 data URL，解出字节交给 core 嵌到「螺丝规格表」的样品图列。
    let mut sample_images: HashMap<String, Vec<u8>> = HashMap::new();
    if group_sheets.contains(&"螺丝规格表") {
        for row in db::get_all(&conn, "螺丝样品图表")? {
            let Some(spec_id) = row.get("screwSpecId").filter(|v| !v.trim().is_empty()) else { continue };
            let Some(bytes) = row.get("dataUrl").and_then(|url| decode_sample_image_data_url(url)) else { continue };
            sample_images.insert(spec_id.clone(), bytes);
        }
    }
    mold_core::excel_export::build_group_workbook_with_images(group_sheets, &tables, &sample_images)
}

/// 把全部分组各导出一个 xlsx，再打成一个 zip（只导出用，不提供 zip 导入）。
pub fn export_all_groups_zip(file_path: &str) -> Result<Vec<u8>, String> {
    use std::io::Write;
    let cursor = std::io::Cursor::new(Vec::new());
    let mut archive = zip::ZipWriter::new(cursor);
    let options = zip::write::SimpleFileOptions::default()
        .compression_method(zip::CompressionMethod::Deflated)
        .unix_permissions(0o600);
    for (group_id, sheets) in EXPORT_GROUPS {
        let bytes = export_group_xlsx(file_path, sheets)?;
        archive
            .start_file(format!("{}.xlsx", group_id), options)
            .map_err(|e| format!("创建 zip 条目「{}」失败: {}", group_id, e))?;
        archive
            .write_all(&bytes)
            .map_err(|e| format!("写入 zip 条目「{}」失败: {}", group_id, e))?;
    }
    let cursor = archive
        .finish()
        .map_err(|e| format!("生成 zip 失败: {}", e))?;
    Ok(cursor.into_inner())
}

/// 解码样品图 data URL（`data:image/jpeg;base64,...`）为图片字节。
fn decode_sample_image_data_url(data_url: &str) -> Option<Vec<u8>> {
    let (_, payload) = data_url.split_once(',')?;
    use base64::Engine;
    base64::engine::general_purpose::STANDARD.decode(payload.trim()).ok()
}

/// 导出全部业务表为单个 Excel（保留旧入口兼容，推荐改用分组导出）。
pub fn export_data(file_path: &str) -> Result<Vec<u8>, String> {
    let all_sheets: Vec<&str> = SHEETS.iter().map(|(name, _)| *name).collect();
    export_group_xlsx(file_path, &all_sheets)
}

pub fn calculate_stock(
    file_path: &str,
    stock_type: &str,
) -> Result<Vec<HashMap<String, String>>, String> {
    let _guard = lock_excel()?;
    calculate_stock_inner(file_path, stock_type)
}

fn calculate_stock_inner(
    file_path: &str,
    stock_type: &str,
) -> Result<Vec<HashMap<String, String>>, String> {
    let conn = db::connect(file_path)?;
    let (info_sheet, order_sheet, use_sheet, stock_sheet, item_id_key) = match stock_type {
        "punch" => (
            "冲头信息表",
            "冲头入库记录",
            "冲头领用记录",
            "冲头库存汇总",
            "punchId",
        ),
        "die" => (
            "牙板信息表",
            "牙板入库记录",
            "牙板领用记录",
            "牙板库存汇总",
            "dieId",
        ),
        "belt" => (
            "皮带信息表",
            "皮带入库记录",
            "皮带使用记录",
            "皮带库存汇总",
            "beltId",
        ),
        "mainMold" => (
            "主模具信息表",
            "主模具入库记录",
            "主模具使用记录",
            "主模具库存汇总",
            "mainMoldId",
        ),
        "scissor" => (
            "剪刀信息表",
            "剪刀入库记录",
            "剪刀使用记录",
            "剪刀库存汇总",
            "scissorId",
        ),
        "upperPunch" => (
            "上冲信息表",
            "上冲入库记录",
            "上冲使用记录",
            "上冲库存汇总",
            "upperPunchId",
        ),
        _ => return Err("未知类型".to_string()),
    };
    let info_items = db::get_all(&conn, info_sheet)?;
    let orders = db::get_all(&conn, order_sheet)?;
    let uses = db::get_all(&conn, use_sheet)?;
    let stock_data: Vec<HashMap<String, String>> = info_items
        .iter()
        .map(|item| {
            let item_id = item.get("id").cloned().unwrap_or_default();
            let total_ordered: i64 = orders
                .iter()
                .filter(|o| {
                    o.get(item_id_key).map(|v| v == &item_id).unwrap_or(false)
                        && o.get("status").map(|v| v == "已到货").unwrap_or(false)
                })
                .filter_map(|o| o.get("quantity").and_then(|q| q.parse::<i64>().ok()))
                .sum();
            let total_used: i64 = uses
                .iter()
                .filter(|u| u.get(item_id_key).map(|v| v == &item_id).unwrap_or(false))
                .filter_map(|u| u.get("quantity").and_then(|q| q.parse::<i64>().ok()))
                .sum();
            let current_stock = total_ordered - total_used;
            let safety_stock: i64 = item
                .get("safety_stock")
                .or_else(|| item.get("safetyStock"))
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
            let mut row = HashMap::new();
            row.insert(item_id_key.to_string(), item_id);
            row.insert(
                "name".to_string(),
                item.get("name").cloned().unwrap_or_default(),
            );
            row.insert("currentStock".to_string(), current_stock.to_string());
            row.insert("safetyStock".to_string(), safety_stock.to_string());
            row.insert(
                "status".to_string(),
                if current_stock < safety_stock {
                    "需入库".to_string()
                } else {
                    "安全".to_string()
                },
            );
            row
        })
        .collect();
    let mut conn = conn;
    db::replace_all(&mut conn, stock_sheet, &stock_data)?;
    Ok(stock_data)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    fn record(fields: &[(&str, &str)]) -> HashMap<String, String> {
        fields
            .iter()
            .map(|(key, value)| (key.to_string(), value.to_string()))
            .collect()
    }

    fn excel_import_test_helper(
        db_path: &str,
        xlsx_path: &Path,
    ) -> Result<HashMap<String, i64>, String> {
        let sheets = list_excel_sheets(xlsx_path.to_str().unwrap())?;
        let pairs: Vec<(String, String)> = sheets
            .into_iter()
            .filter(|info| !info.system_calculated)
            .map(|info| (info.name, info.table))
            .collect();
        import_sheets_from_xlsx(db_path, xlsx_path.to_str().unwrap(), &pairs)
    }



    /// 导出「螺丝规格」分组时，样品图作为图片嵌进 螺丝规格表 的「样品图」列（xlsx 内出现 media）。
    #[test]
    fn export_excel_group_embeds_sample_images() {
        use base64::Engine as _;
        let db_path = std::env::temp_dir()
            .join(format!("mold-export-sample-{}.db", uuid::Uuid::new_v4().simple()))
            .to_string_lossy()
            .to_string();
        let conn = db::connect(&db_path).unwrap();
        db::init_schema(&conn).unwrap();
        let mut spec = HashMap::new();
        spec.insert("id".to_string(), "LS0001".to_string());
        spec.insert("name".to_string(), "M3x8".to_string());
        db::insert_row(&conn, "螺丝规格表", &spec).unwrap();
        let img = image::RgbImage::from_fn(80, 80, |x, y| image::Rgb([x as u8, y as u8, 180]));
        let mut jpeg = Vec::new();
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut std::io::Cursor::new(&mut jpeg), 80)
            .encode_image(&img)
            .unwrap();
        let mut sample = HashMap::new();
        sample.insert("id".to_string(), "YP0001".to_string());
        sample.insert("screwSpecId".to_string(), "LS0001".to_string());
        sample.insert(
            "dataUrl".to_string(),
            format!(
                "data:image/jpeg;base64,{}",
                base64::engine::general_purpose::STANDARD.encode(&jpeg)
            ),
        );
        sample.insert("mimeType".to_string(), "image/jpeg".to_string());
        db::insert_row(&conn, "螺丝样品图表", &sample).unwrap();
        drop(conn);

        let bytes = export_group_xlsx(&db_path, &["螺丝规格表"]).unwrap();
        let mut archive = zip::ZipArchive::new(std::io::Cursor::new(bytes)).unwrap();
        let names: Vec<String> = (0..archive.len())
            .map(|i| archive.by_index(i).unwrap().name().to_string())
            .collect();
        assert!(
            names.iter().any(|name| name.starts_with("xl/media/")),
            "xlsx 里应有嵌入的样品图: {:?}",
            names
        );
        assert!(names.iter().any(|name| name.contains("drawings/drawing")));
        // 表头应有「样品图」列
        let mut xml = String::new();
        for i in 0..archive.len() {
            let mut entry = archive.by_index(i).unwrap();
            if entry.name() == "xl/sharedStrings.xml" || entry.name() == "xl/worksheets/sheet1.xml" {
                use std::io::Read;
                let mut buf = String::new();
                let _ = entry.read_to_string(&mut buf);
                xml.push_str(&buf);
            }
        }
        assert!(xml.contains("样品图"), "导出的螺丝规格表应有样品图表头");
        let _ = std::fs::remove_file(&db_path);
    }

    /// 全部导出 zip：每个分组一个 xlsx 条目。
    #[test]
    fn export_all_groups_zip_contains_each_group_workbook() {
        let db_path = std::env::temp_dir()
            .join(format!("mold-export-zip-{}.db", uuid::Uuid::new_v4().simple()))
            .to_string_lossy()
            .to_string();
        let conn = db::connect(&db_path).unwrap();
        db::init_schema(&conn).unwrap();
        drop(conn);

        let bytes = export_all_groups_zip(&db_path).unwrap();
        let mut archive = zip::ZipArchive::new(std::io::Cursor::new(bytes)).unwrap();
        let names: Vec<String> = (0..archive.len())
            .map(|i| archive.by_index(i).unwrap().name().to_string())
            .collect();
        assert_eq!(names.len(), EXPORT_GROUPS.len());
        assert!(names.contains(&"螺丝规格.xlsx".to_string()), "{:?}", names);
        assert!(names.contains(&"冲头.xlsx".to_string()));
        assert!(names.contains(&"上冲.xlsx".to_string()));
        // 每个条目都是合法 xlsx（zip 内再套 zip，PK 头）
        for i in 0..archive.len() {
            let mut entry = archive.by_index(i).unwrap();
            let mut head = [0u8; 2];
            use std::io::Read;
            entry.read_exact(&mut head).unwrap();
            assert_eq!(&head, b"PK");
        }
        let _ = std::fs::remove_file(&db_path);
    }

    #[test]
    fn punch_short_and_full_names_share_unique_key() {
        let short = record(&[("name", "30R"), ("spec", "14.0 mm"), ("material", "SKD11")]);
        let full = record(&[("name", "JMR M30"), ("spec", "14"), ("material", "skd11")]);
        assert_eq!(
            business_unique_key("冲头信息表", &short),
            business_unique_key("冲头信息表", &full)
        );
    }

    #[test]
    fn die_numeric_diameters_share_unique_key() {
        let left = record(&[
            ("name", "牙板 A"),
            ("machineType", "M12"),
            ("wireDiameter", "Φ14.0 mm"),
        ]);
        let right = record(&[
            ("name", "牙板A"),
            ("machineType", "m12"),
            ("wireDiameter", "14"),
        ]);
        assert_eq!(
            business_unique_key("牙板信息表", &left),
            business_unique_key("牙板信息表", &right)
        );
    }

    #[test]
    fn invalid_import_rejected() {
        // 数据库创建后导入非法 Excel 不应影响数据库结构
        let root =
            std::env::temp_dir().join(format!("mold-excel-import-test-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&root).unwrap();
        let path = root.join("mold-data.db");
        let conn = db::connect(path.to_str().unwrap()).unwrap();
        db::init_schema(&conn).unwrap();
        drop(conn);
        let invalid = root.join("invalid.xlsx");
        fs::write(&invalid, b"not-an-xlsx").unwrap();
        let result = excel_import_test_helper(path.to_str().unwrap(), &invalid);
        assert!(result.is_err());
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn update_excludes_current_record_but_rejects_other_duplicate() {
        let rows = vec![
            record(&[
                ("id", "CT1"),
                ("name", "30R"),
                ("spec", "14"),
                ("material", "SKD11"),
            ]),
            record(&[
                ("id", "CT2"),
                ("name", "31R"),
                ("spec", "15"),
                ("material", "SKD11"),
            ]),
        ];
        assert!(ensure_unique_record("冲头信息表", &rows[0], &rows, Some("CT1")).is_ok());

        let duplicate = record(&[
            ("id", "CT2"),
            ("name", "JMR M30"),
            ("spec", "14.0"),
            ("material", "skd11"),
        ]);
        assert_eq!(
            ensure_unique_record("冲头信息表", &duplicate, &rows, Some("CT2")),
            Err("DUPLICATE_RECORD|冲头|CT1".to_string())
        );
    }
}

pub fn get_default_file_path() -> String {
    let base = if cfg!(debug_assertions) {
        std::env::current_dir()
            .map(|p| p.join("..").join("data").to_string_lossy().to_string())
            .unwrap_or_else(|_| "./data".to_string())
    } else {
        std::env::current_exe()
            .ok()
            .and_then(|p| {
                p.parent()
                    .map(|d| d.join("data").to_string_lossy().to_string())
            })
            .unwrap_or_else(|| "./data".to_string())
    };
    format!("{}/mold-data.db", base)
}

/// 生成二维码 PNG（300x300，白底黑块），返回字节流
fn make_qr_png(content: &str) -> Result<Vec<u8>, String> {
    use image::Luma;
    use qrcode::QrCode;
    let code = QrCode::new(content.as_bytes()).map_err(|e| format!("二维码生成失败: {}", e))?;
    let image = code
        .render::<Luma<u8>>()
        .min_dimensions(300, 300)
        .build();
    let mut buf = std::io::Cursor::new(Vec::<u8>::new());
    image
        .write_to(&mut buf, image::ImageFormat::Png)
        .map_err(|e| format!("二维码 PNG 编码失败: {}", e))?;
    Ok(buf.into_inner())
}

/// 生成包装箱标签 Excel（A4 竖向，每页 10 个标签 5行×2列，复刻原表格布局）
pub fn export_box_labels(input: &BoxLabelInput) -> Result<Vec<u8>, String> {
    let mut workbook = Workbook::new();
    // 单元格边框：四周细线（黑色 #000），无底色，对齐原表
    let field_label_fmt = Format::new()
        .set_font_size(10)
        .set_border(FormatBorder::Thin)
        .set_border_color(rust_xlsxwriter::Color::RGB(0x000000))
        .set_align(FormatAlign::Left)
        .set_align(FormatAlign::VerticalCenter);
    let field_value_fmt = Format::new()
        .set_font_size(11)
        .set_border(FormatBorder::Thin)
        .set_border_color(rust_xlsxwriter::Color::RGB(0x000000))
        .set_align(FormatAlign::Center)
        .set_align(FormatAlign::VerticalCenter);
    // 标题字段名（"名称及规格"）：sz10 左对齐
    let label_key_fmt = Format::new()
        .set_font_size(10)
        .set_border(FormatBorder::Thin)
        .set_border_color(rust_xlsxwriter::Color::RGB(0x000000))
        .set_align(FormatAlign::Left)
        .set_align(FormatAlign::VerticalCenter);
    // 标题值（规格名）：sz9 居中换行
    let label_name_fmt = Format::new()
        .set_font_size(9)
        .set_border(FormatBorder::Thin)
        .set_border_color(rust_xlsxwriter::Color::RGB(0x000000))
        .set_align(FormatAlign::Center)
        .set_align(FormatAlign::VerticalCenter)
        .set_text_wrap();
    // 公司名行：sz10 居中跨整行
    let company_fmt = Format::new()
        .set_font_size(10)
        .set_border(FormatBorder::Thin)
        .set_border_color(rust_xlsxwriter::Color::RGB(0x000000))
        .set_align(FormatAlign::Center)
        .set_align(FormatAlign::VerticalCenter);

    // 每 10 个 row 一组，每组一个 sheet，sheet 内 5 行 × 2 列共 10 个标签。
    for (page_idx, page_rows) in input.rows.chunks(10).enumerate() {
        let mut sheet = workbook
            .add_worksheet()
            .set_name(format!("标签{}", page_idx + 1))
            .map_err(|e| e.to_string())?;
        // A4 竖向，scale 95%
        sheet
            .set_paper_size(9)
            .set_portrait()
            .set_margins(0.197, 0.118, 0.197, 0.118, 0.157, 0.078)
            .set_print_scale(95);

        // 列宽（对齐原表 4.2X13三价兰白包装箱标识）：
        //   A=10.28 (字段名) | B=9.38 C=6.17 (值) | D=3.67 E=18.08 (二维码区) | F=4.0 (列间距)
        //   G=10.43 | H=9.38 I=6.17 | J=3.67 K=12.5
        const COL_WIDTHS: [f64; 11] = [
            10.28, 9.38, 6.17, 3.67, 18.08, // 左标签 A-E
            4.0,                            // F 间距
            10.43, 9.38, 6.17, 3.67, 12.5,  // 右标签 G-K
        ];
        for (i, w) in COL_WIDTHS.iter().enumerate() {
            sheet.set_column_width(i as u16, *w).map_err(|e| e.to_string())?;
        }

        // 为本页每个标签生成二维码
        let mut qr_pngs: Vec<Vec<u8>> = Vec::with_capacity(page_rows.len());
        for r in page_rows {
            let batch_compact = r.batch_no.replace('-', "").replace('/', "");
            let qr_content = format!(
                "{}-{}-{}-{}",
                input.company_code, r.repo_no, batch_compact, r.pack_qty
            );
            qr_pngs.push(make_qr_png(&qr_content)?);
        }

        // 放置本页所有标签（最多 10 个，5 行 × 2 列）
        for (slot_idx, row_data) in page_rows.iter().enumerate() {
            let column_offset: u16 = if slot_idx % 2 == 0 { 0 } else { 6 };
            let row_offset: u32 = (slot_idx / 2) as u32 * 8;
            let qr_png = &qr_pngs[slot_idx];

            write_one_label(
                &mut sheet,
                row_offset,
                column_offset,
                row_data,
                &input.company_name,
                &label_name_fmt,
                &label_key_fmt,
                &field_label_fmt,
                &field_value_fmt,
                &company_fmt,
                qr_png,
            )
            .map_err(|e| e.to_string())?;
        }
    }
    let buffer = workbook
        .save_to_buffer()
        .map_err(|e| format!("生成 Excel 失败: {}", e))?;
    Ok(buffer)
}

/// 在指定 (row_offset, column_offset) 处写入一个标签（7 行 × 5 列布局，对齐原表）。
/// 列布局（相对 column_offset）：
///   c(0) = 字段名  | c(1):c(2) = 值合并  | c(3):c(4) = 二维码区（仅 row 1-5 合并）
/// 行布局（相对 row_offset）：
///   row0 名称及规格（不拆行） | row1-4 数据行 | row5 包装数量 | row6 公司名
///   二维码 row0-row4 合并（D1:E5）
fn write_one_label(
    sheet: &mut rust_xlsxwriter::Worksheet,
    row_offset: u32,
    column_offset: u16,
    row_data: &BoxLabelRow,
    company_name: &str,
    label_name_fmt: &rust_xlsxwriter::Format,
    label_key_fmt: &rust_xlsxwriter::Format,
    field_label_fmt: &rust_xlsxwriter::Format,
    field_value_fmt: &rust_xlsxwriter::Format,
    company_fmt: &rust_xlsxwriter::Format,
    qr_png: &[u8],
) -> Result<(), rust_xlsxwriter::XlsxError> {
    let c = |col: u16| -> u16 { column_offset + col };

    // 行 1（32pt）：名称及规格 + 规格值（同行）
    //   A = 字段名 sz10 左对齐 | B:C = 值 sz9 居中换行 | D:E = 二维码区
    sheet.set_row_height(row_offset, 32.0)?;
    sheet.write_string_with_format(row_offset, c(0), "名称及规格", label_key_fmt)?;
    sheet.merge_range(
        row_offset,
        c(1),
        row_offset,
        c(2),
        &row_data.name_spec,
        label_name_fmt,
    )?;

    // 行 2-5（22pt）：4 行数据（品号 / 生产批号 / 最小包装数量 / 内包装数量）
    //   A = 字段名 | B:C = 值合并居中
    let fields: [(&str, String); 4] = [
        ("品　号", row_data.repo_no.clone()),
        ("生产批号", row_data.batch_no.clone()),
        (
            "最小包装数量",
            format!("{}PCS", row_data.min_pack_qty),
        ),
        (
            "内包装数量",
            format!("{}（{}）", row_data.inner_pack_qty, row_data.inner_pack_unit),
        ),
    ];
    for (i, (label, value)) in fields.iter().enumerate() {
        let r = row_offset + 1 + i as u32;
        sheet.set_row_height(r, 22.0)?;
        sheet.write_string_with_format(r, c(0), *label, field_label_fmt)?;
        sheet.merge_range(r, c(1), r, c(2), value.as_str(), field_value_fmt)?;
    }

    // 行 6（22pt）：包装数量（值合并 B:E，居中显示——合并区宽视觉靠左）
    let r6 = row_offset + 5;
    let pack_str = format!("{}PCS", row_data.pack_qty);
    sheet.set_row_height(r6, 22.0)?;
    sheet.write_string_with_format(r6, c(0), "包装数量", field_label_fmt)?;
    sheet.merge_range(r6, c(1), r6, c(4), pack_str.as_str(), field_value_fmt)?;

    // 行 7：公司名（合并 A:E 整行 5 列，居中）
    let r7 = row_offset + 6;
    sheet.set_row_height(r7, 22.0)?;
    sheet.merge_range(r7, c(0), r7, c(4), company_name, company_fmt)?;

    // 二维码：覆盖 row1-5（名称及规格 + 4 行数据），即 D1:E5 合并
    //   5 行总高度 = 32 + 22*4 = 120pt。缩放到合理尺寸覆盖此区域
    let qr_image = Image::new_from_buffer(qr_png)?
        .set_width(120)
        .set_height(120);
    sheet.insert_image_with_offset(row_offset, c(3), &qr_image, 2, 2)?;

    Ok(())
}
