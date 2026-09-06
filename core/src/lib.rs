//! 螺丝管理核心计算库（纯逻辑，无 IO、无网络、无文件系统）。
//!
//! - **Tauri 桌面端**：作为普通 crate 依赖，直接调用（原生性能）。
//! - **Web 端**：`wasm-bindgen` 导出，编译为 wasm32 供浏览器调用（库存计算等）。
//!
//! 目前实现：库存计算（与 `src-tauri/src/excel.rs::calculate_stock_inner` 逻辑对齐）、
//! Excel 导出（rust_xlsxwriter，桌面端/Web 端共用同一份生成逻辑）。

/// Excel 导出核心逻辑（列定义 + 工作簿生成 + WASM 导出）。
pub mod excel_export;

/// Excel 导入解析核心逻辑（calamine 读取 + 工作表识别 + WASM 导出）。
pub mod excel_import;

/// 业务唯一键与名称/尺寸归一化（防重复录入，桌面原生 + WASM 共用）。
pub mod dedup;

use serde::{Deserialize, Serialize};
use std::collections::HashMap;

/// 库存计算输入：某类业务的主信息、入库记录、领用/使用记录。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct StockInput {
    /// 主信息表行（如冲头信息表），字段：id / name / safetyStock（或 safety_stock）。
    pub info_items: Vec<HashMap<String, String>>,
    /// 入库记录（如冲头入库记录），字段：<itemIdKey> / quantity / status。
    pub orders: Vec<HashMap<String, String>>,
    /// 领用/使用记录，字段：<itemIdKey> / quantity。
    pub uses: Vec<HashMap<String, String>>,
    /// 主信息 id 在出入库记录中的列名（如 punchId / dieId）。
    pub item_id_key: String,
    /// 安全库存列名（兼容 safetyStock / safety_stock）。
    pub safety_stock_key: String,
}

/// 库存汇总结果行。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct StockRow {
    #[serde(rename = "itemIdKey")]
    pub item_id_key: String,
    #[serde(rename = "itemId")]
    pub item_id: String,
    pub name: String,
    #[serde(rename = "currentStock")]
    pub current_stock: i64,
    #[serde(rename = "safetyStock")]
    pub safety_stock: i64,
    pub status: String,
}

/// 解析字符串为 i64，失败返回 0。
fn parse_i64(s: &str) -> i64 {
    s.trim().parse::<i64>().unwrap_or(0)
}

/// 库存计算（纯函数）。
///
/// 逻辑与桌面端 `calculate_stock_inner` 完全一致：
/// `currentStock = Σ(已到货入库量) - Σ(领用量)`；`status = 需入库 if currentStock < safetyStock else 安全`。
pub fn calculate_stock(input: &StockInput) -> Vec<StockRow> {
    let item_id_key = &input.item_id_key;
    let safety_key = &input.safety_stock_key;

    input
        .info_items
        .iter()
        .map(|item| {
            let item_id = item.get("id").cloned().unwrap_or_default();

            // 已到货入库量合计
            let total_ordered: i64 = input
                .orders
                .iter()
                .filter(|o| {
                    o.get(item_id_key).map(|v| v == &item_id).unwrap_or(false)
                        && o.get("status").map(|v| v == "已到货").unwrap_or(false)
                })
                .map(|o| parse_i64(o.get("quantity").map(String::as_str).unwrap_or("")))
                .sum();

            // 领用量合计
            let total_used: i64 = input
                .uses
                .iter()
                .filter(|u| u.get(item_id_key).map(|v| v == &item_id).unwrap_or(false))
                .map(|u| parse_i64(u.get("quantity").map(String::as_str).unwrap_or("")))
                .sum();

            let current_stock = total_ordered - total_used;

            let safety_stock = item
                .get(safety_key)
                .map(|s| parse_i64(s))
                .unwrap_or(0);

            StockRow {
                item_id_key: item_id_key.clone(),
                item_id,
                name: item.get("name").cloned().unwrap_or_default(),
                current_stock,
                safety_stock,
                status: if current_stock < safety_stock {
                    "需入库".to_string()
                } else {
                    "安全".to_string()
                },
            }
        })
        .collect()
}

/// 库存计算（JSON 输入 → JSON 输出）。Tauri 与 Web 通用。
pub fn calculate_stock_json(input_json: &str) -> Result<String, String> {
    let input: StockInput = serde_json::from_str(input_json).map_err(|e| e.to_string())?;
    let rows = calculate_stock(&input);
    serde_json::to_string(&rows).map_err(|e| e.to_string())
}

// ========== WASM 导出（仅 wasm32 编译时启用） ==========
#[cfg(target_arch = "wasm32")]
mod wasm_export {
    use wasm_bindgen::prelude::*;

    /// Web 端调用入口：输入 JSON，输出 JSON 数组字符串。
    #[wasm_bindgen]
    pub fn calculate_stock(input_json: &str) -> Result<String, JsValue> {
        super::calculate_stock_json(input_json).map_err(|e| JsValue::from_str(&e))
    }

    /// 业务唯一键：输入 sheet 名 + 行 JSON，输出归一化键（无唯一键的表返回空串）。
    #[wasm_bindgen]
    pub fn business_unique_key(sheet_name: &str, record_json: &str) -> Result<String, JsValue> {
        super::dedup::business_unique_key_json(sheet_name, record_json).map_err(|e| JsValue::from_str(&e))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn record(pairs: &[(&str, &str)]) -> HashMap<String, String> {
        pairs
            .iter()
            .map(|(k, v)| (k.to_string(), v.to_string()))
            .collect()
    }

    #[test]
    fn stock_basic() {
        let input = StockInput {
            info_items: vec![record(&[("id", "P1"), ("name", "冲头A"), ("safetyStock", "5")])],
            orders: vec![
                record(&[("punchId", "P1"), ("quantity", "10"), ("status", "已到货")]),
                record(&[("punchId", "P1"), ("quantity", "3"), ("status", "已到货")]),
                record(&[("punchId", "P1"), ("quantity", "99"), ("status", "在途")]),
            ],
            uses: vec![record(&[("punchId", "P1"), ("quantity", "4")])],
            item_id_key: "punchId".to_string(),
            safety_stock_key: "safetyStock".to_string(),
        };
        let rows = calculate_stock(&input);
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].current_stock, 10 + 3 - 4); // 9（在途不入）
        assert_eq!(rows[0].status, "安全"); // 9 >= 5 → 安全
    }

    #[test]
    fn stock_json_roundtrip() {
        let input = StockInput {
            info_items: vec![record(&[("id", "P2"), ("name", "冲头B"), ("safetyStock", "2")])],
            orders: vec![record(&[("punchId", "P2"), ("quantity", "1"), ("status", "已到货")])],
            uses: vec![],
            item_id_key: "punchId".to_string(),
            safety_stock_key: "safetyStock".to_string(),
        };
        let json = serde_json::to_string(&input).unwrap();
        let out = calculate_stock_json(&json).unwrap();
        let rows: Vec<StockRow> = serde_json::from_str(&out).unwrap();
        assert_eq!(rows[0].current_stock, 1);
        assert_eq!(rows[0].status, "需入库"); // 1 < 2
    }
}
