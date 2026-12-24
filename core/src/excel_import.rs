//! Excel 导入解析核心逻辑（纯内存读取，无文件系统依赖）。
//!
//! - **Tauri 桌面端**：rlib 调用（读文件 bytes 传入）。
//! - **Web 端**：wasm-bindgen 导出（浏览器传入 File 字节）。
//!
//! 两端共用同一份 calamine 解析 + 工作表识别/表头映射/清洗逻辑，
//! 保证导入行为完全一致（含整表替换语义由调用方各自落地）。

use calamine::{Data, Reader, Xlsx};
use serde::Serialize;
use std::collections::HashMap;
use std::io::Cursor;

use crate::excel_export::SHEETS;

/// calamine 单元格 → String（与桌面端 excel.rs::cell_to_string 一致）。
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

/// 获取某业务表的英文字段列表（按 SHEETS 列定义顺序）。
fn get_column_keys(sheet_name: &str) -> Vec<&'static str> {
    for &(name, cols) in SHEETS {
        if name == sheet_name {
            return cols.iter().map(|&(_, key)| key).collect();
        }
    }
    vec![]
}

fn trimmed_sheet_name(name: &str) -> String {
    name.trim().trim_matches('\u{3000}').trim().to_string()
}

/// 按表头特征匹配业务表：返回 (SHEETS 索引, 匹配列数)，歧义时返回 None。
fn match_table_by_header(header: &[String]) -> Option<(usize, usize)> {
    let mut best: Option<(usize, usize)> = None;
    for (idx, &(_, columns)) in SHEETS.iter().enumerate() {
        let matched = columns
            .iter()
            .filter(|(header_name, _)| {
                header
                    .iter()
                    .any(|cell| trimmed_sheet_name(cell) == *header_name)
            })
            .count();
        let threshold = (columns.len() / 2).max(2);
        if matched >= threshold {
            let is_better = match best {
                Some((_, current)) => matched > current,
                None => true,
            };
            if is_better {
                best = Some((idx, matched));
            }
        }
    }
    let (best_idx, best_count) = best?;
    // 唯一性：不存在第二个表达到相同匹配数
    let mut tied = 0;
    for (idx, &(_, columns)) in SHEETS.iter().enumerate() {
        let matched = columns
            .iter()
            .filter(|(header_name, _)| {
                header
                    .iter()
                    .any(|cell| trimmed_sheet_name(cell) == *header_name)
            })
            .count();
        if idx != best_idx && matched == best_count {
            tied += 1;
        }
    }
    if tied > 0 {
        return None;
    }
    Some((best_idx, best_count))
}

/// Excel 导入识别结果：每个可识别工作表对应哪个业务表，以及行数与来源方式。
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ExcelSheetInfo {
    /// Excel 中的原始工作表名
    pub name: String,
    /// 识别到的系统业务表名
    pub table: String,
    /// 是否通过表头特征识别（表名不匹配时）
    pub matched_by_header: bool,
    /// 数据行数（不含表头）
    pub row_count: i64,
    /// 是否为系统自动计算的库存汇总表（导入时忽略）
    pub system_calculated: bool,
}

/// 从内存字节打开 xlsx 工作簿。
fn open_xlsx(bytes: &[u8]) -> Result<Xlsx<Cursor<&[u8]>>, String> {
    Xlsx::new(Cursor::new(bytes)).map_err(|e| format!("打开 Excel 文件失败: {}", e))
}

/// 列出 Excel 字节中可识别的业务表（名称匹配优先，否则按表头特征识别）。
/// 与桌面端 `excel.rs::list_excel_sheets` 完全一致。
pub fn list_excel_sheets_from_bytes(bytes: &[u8]) -> Result<Vec<ExcelSheetInfo>, String> {
    let mut workbook = open_xlsx(bytes)?;
    let names = workbook.sheet_names().to_vec();
    let mut result = Vec::new();
    for name in names {
        let range = match workbook.worksheet_range(&name) {
            Ok(range) => range,
            Err(_) => continue,
        };
        let header: Vec<String> = range
            .rows()
            .next()
            .map(|row| {
                row.iter()
                    .map(|cell| trimmed_sheet_name(&cell_to_string(cell)))
                    .collect()
            })
            .unwrap_or_default();
        let data_rows = range.rows().count().saturating_sub(1) as i64;

        // 1) 名称精确匹配（容错首尾空格）
        let table = SHEETS
            .iter()
            .find(|(sheet, _)| trimmed_sheet_name(&name) == **sheet)
            .map(|(sheet, _)| sheet.to_string());

        let (table, matched_by_header) = match table {
            Some(table) => (table, false),
            None => match match_table_by_header(&header) {
                Some((idx, _)) => (SHEETS[idx].0.to_string(), true),
                None => continue, // 名称与表头都无法识别，忽略
            },
        };

        result.push(ExcelSheetInfo {
            name,
            table: table.clone(),
            matched_by_header,
            row_count: data_rows,
            system_calculated: table.ends_with("库存汇总"),
        });
    }
    if result.is_empty() {
        return Err("Excel 文件中没有可识别的业务表".to_string());
    }
    Ok(result)
}

/// 按表头映射读取指定工作表的数据（列顺序无关，缺列安全，多余列忽略）。
/// 与桌面端 `excel.rs::read_xlsx_sheet_mapped` 完全一致。
fn read_xlsx_sheet_mapped_workbook(
    workbook: &mut Xlsx<Cursor<&[u8]>>,
    excel_sheet: &str,
    table_name: &str,
) -> Result<Vec<HashMap<String, String>>, String> {
    let range = workbook
        .worksheet_range(excel_sheet)
        .map_err(|e| format!("读取工作表「{}」失败: {}", excel_sheet, e))?;
    let columns = SHEETS
        .iter()
        .find(|(name, _)| *name == table_name)
        .map(|(_, columns)| columns)
        .ok_or_else(|| format!("未知业务表「{}」", table_name))?;
    let mut col_index: HashMap<String, usize> = HashMap::new();
    if let Some(header_row) = range.rows().next() {
        for (col_idx, cell) in header_row.iter().enumerate() {
            let header = trimmed_sheet_name(&cell_to_string(cell));
            if let Some(&(_, key)) = columns
                .iter()
                .find(|(header_name, _)| header == *header_name)
            {
                col_index.insert(key.to_string(), col_idx);
            }
        }
    }
    // 兼容旧版「螺丝规格表」表头：旧导出把客户/编号/电镀/备注放在规格表里，
    // 现在改到「螺丝客户编号表」；旧文件导入时仍读出这些列，由调用方转成编号行。
    if table_name == "螺丝规格表" {
        let legacy_headers: &[(&str, &str)] = &[
            ("客户名", "customer"),
            ("外部ID", "externalId"),
            ("客户库存码", "customerInventoryCode"),
            ("电镀", "plating"),
            ("其他备注", "remark"),
        ];
        if let Some(header_row) = range.rows().next() {
            for (col_idx, cell) in header_row.iter().enumerate() {
                let header = trimmed_sheet_name(&cell_to_string(cell));
                for &(header_name, key) in legacy_headers {
                    if header == header_name && !col_index.contains_key(key) {
                        col_index.insert(key.to_string(), col_idx);
                    }
                }
            }
        }
    }
    if col_index.is_empty() {
        return Err(format!(
            "工作表「{}」的表头与「{}」定义不匹配，无法导入",
            excel_sheet, table_name
        ));
    }
    let mut items = Vec::new();
    for (row_idx, row) in range.rows().enumerate() {
        if row_idx == 0 {
            continue;
        }
        let mut item = HashMap::new();
        for (key, col_idx) in &col_index {
            if let Some(cell) = row.get(*col_idx) {
                item.insert(key.clone(), normalize_value(cell_to_string(cell)));
            }
        }
        items.push(item);
    }
    Ok(items)
}

/// 一次性解析多个选中的工作表（同一工作簿只打开一次）。
/// selections 为 (Excel 工作表名, 目标业务表名)；库存汇总表一律忽略。
/// 返回 { 业务表名: 行数据 }。与桌面端 `import_sheets_from_xlsx` 的解析阶段一致。
pub fn parse_import_from_bytes(
    bytes: &[u8],
    selections: &[(String, String)],
) -> Result<HashMap<String, Vec<HashMap<String, String>>>, String> {
    let mut workbook = open_xlsx(bytes)?;
    let mut out = HashMap::new();
    for (excel_sheet, table) in selections {
        if table.ends_with("库存汇总") {
            continue; // 系统计算表，忽略导入
        }
        let rows = read_xlsx_sheet_mapped_workbook(&mut workbook, excel_sheet, table)?;
        out.insert(table.clone(), rows);
    }
    Ok(out)
}

/// 旧版兼容：读取单个工作表的原始行（按系统列位置，不做表头映射）。
/// 桌面端旧数据迁移 `excel.rs::read_xlsx_all` 使用；Web 端不使用。
pub fn read_xlsx_all_from_bytes(bytes: &[u8], sheet_name: &str) -> Result<Vec<HashMap<String, String>>, String> {
    let mut workbook = open_xlsx(bytes)?;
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

// ========== WASM 导出（仅 wasm32 编译时启用） ==========
#[cfg(target_arch = "wasm32")]
mod wasm_export {
    use wasm_bindgen::prelude::*;

    /// 列出可识别业务表：输入 xlsx 字节，输出 JSON 数组字符串。
    #[wasm_bindgen]
    pub fn list_excel_sheets(bytes: &[u8]) -> Result<String, JsValue> {
        super::list_excel_sheets_from_bytes(bytes)
            .map(|v| serde_json::to_string(&v).unwrap_or_else(|_| "[]".to_string()))
            .map_err(|e| JsValue::from_str(&e))
    }

    /// 解析导入数据：输入 xlsx 字节 + selections JSON
    /// `[{"excel_sheet": "...", "table": "..."}]`，
    /// 输出 `{ 业务表名: 行数组 }` 的 JSON 字符串。
    #[wasm_bindgen]
    pub fn parse_import_xlsx(bytes: &[u8], selections_json: &str) -> Result<String, JsValue> {
        #[derive(serde::Deserialize)]
        struct Selection {
            excel_sheet: String,
            table: String,
        }
        let selections: Vec<Selection> =
            serde_json::from_str(selections_json).map_err(|e| JsValue::from_str(&format!("解析选择参数失败: {}", e)))?;
        let pairs: Vec<(String, String)> = selections
            .into_iter()
            .map(|s| (s.excel_sheet, s.table))
            .collect();
        super::parse_import_from_bytes(bytes, &pairs)
            .and_then(|m| serde_json::to_string(&m).map_err(|e| e.to_string()))
            .map_err(|e| JsValue::from_str(&e))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalize_value_cleans_json_array() {
        assert_eq!(normalize_value("[\"30R特\"]".to_string()), "30R特");
        assert_eq!(normalize_value("abc".to_string()), "abc");
    }

    #[test]
    fn get_column_keys_returns_sheet_keys() {
        let keys = get_column_keys("螺丝规格表");
        assert!(keys.contains(&"id"));
        assert!(keys.contains(&"name"));
        assert!(keys.contains(&"punch"));
    }
}
