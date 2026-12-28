//! Excel 导出核心逻辑（纯逻辑，无 IO）。
//!
//! - **Tauri 桌面端**：rlib 直接调用（读 SQLite 后传入行数据）。
//! - **Web 端**：wasm-bindgen 导出 `export_group_xlsx_wasm`，浏览器传入 IndexedDB 行数据。
//!
//! 两端共用同一份 rust_xlsxwriter 生成逻辑，保证导出的 Excel 完全一致
//! （表头/样式/列宽/冲头列简写+规格 等）。

use std::collections::HashMap;

/// 全量业务表导出列定义：`(表名, &[(中文表头, 英文字段)])`。
/// 单一真源：桌面端 `excel.rs` 通过 `pub use mold_core::excel_export::SHEETS;` 复用。
pub const SHEETS: &[(&str, &[(&str, &str)])] = &[
    (
        "螺丝规格表",
        &[
            ("内部ID", "id"),
            ("螺丝名称", "name"),
            ("螺丝头型", "headType"),
            ("冲头", "punch"),
            ("牙型", "threadType"),
            ("牙板", "die"),
            ("头/垫片大小", "headSize"),
            ("头高", "headHeight"),
            ("长度", "length"),
            ("牙径", "threadDiameter"),
            ("光钉长度", "shankLength"),
            ("线材", "wireMaterial"),
            ("备注", "remark"),
        ],
    ),
    (
        // 一规格多客户编号：客户/外部ID/客户库存码/电镀在这一层（备注属于螺丝规格本身，不在客户编号里）
        "螺丝客户编号表",
        &[
            ("内部ID", "id"),
            ("螺丝规格ID", "screwSpecId"),
            ("客户名", "customer"),
            ("外部ID", "externalId"),
            ("客户库存码", "customerInventoryCode"),
            ("电镀", "plating"),
        ],
    ),
    (
        // 独立样品图（一规格一张）：缩过的 JPEG data URL 直接存 SQLite，不走附件目录。
        // 不加入 EXPORT_GROUPS，避免把 base64 文本导进 Excel（Excel 导出改为嵌图片）。
        "螺丝样品图表",
        &[
            ("样品图ID", "id"),
            ("螺丝规格ID", "screwSpecId"),
            ("图片数据", "dataUrl"),
            ("图片类型", "mimeType"),
            ("大小", "size"),
            ("更新时间", "updatedAt"),
        ],
    ),
    (
        "冲头信息表",
        &[
            ("内部ID", "id"),
            ("名称", "name"),
            ("规格", "spec"),
            ("材质", "material"),
            ("安全库存", "safetyStock"),
            ("备注", "remark"),
        ],
    ),
    (
        "冲头入库记录",
        &[
            ("入库ID", "id"),
            ("冲头ID", "punchId"),
            ("入库数量", "quantity"),
            ("入库时间", "orderDate"),
            ("到货状态", "status"),
            ("备注", "remark"),
        ],
    ),
    (
        "冲头领用记录",
        &[
            ("领用ID", "id"),
            ("冲头ID", "punchId"),
            ("领用人", "user"),
            ("领用数量", "quantity"),
            ("领用时间", "useDate"),
            ("备注", "remark"),
        ],
    ),
    (
        "冲头-螺丝规格关联",
        &[
            ("关联ID", "id"),
            ("冲头ID", "punchId"),
            ("螺丝规格ID", "screwSpecId"),
            ("备注", "remark"),
            ("外显", "isPrimary"),
        ],
    ),
    (
        "冲头库存汇总",
        &[
            ("冲头ID", "punchId"),
            ("名称", "name"),
            ("当前库存", "currentStock"),
            ("安全库存", "safetyStock"),
            ("库存状态", "status"),
        ],
    ),
    (
        "牙板信息表",
        &[
            ("内部ID", "id"),
            ("名称", "name"),
            ("机型", "machineType"),
            ("线径", "wireDiameter"),
            ("安全库存", "safetyStock"),
            ("备注", "remark"),
        ],
    ),
    (
        "牙板入库记录",
        &[
            ("入库ID", "id"),
            ("牙板ID", "dieId"),
            ("入库数量", "quantity"),
            ("入库时间", "orderDate"),
            ("到货状态", "status"),
            ("备注", "remark"),
        ],
    ),
    (
        "牙板领用记录",
        &[
            ("领用ID", "id"),
            ("牙板ID", "dieId"),
            ("领用人", "user"),
            ("领用数量", "quantity"),
            ("领用时间", "useDate"),
            ("备注", "remark"),
        ],
    ),
    (
        "牙板-螺丝规格关联",
        &[
            ("关联ID", "id"),
            ("牙板ID", "dieId"),
            ("螺丝规格ID", "screwSpecId"),
            ("备注", "remark"),
            ("外显", "isPrimary"),
        ],
    ),
    (
        "牙板库存汇总",
        &[
            ("牙板ID", "dieId"),
            ("名称", "name"),
            ("当前库存", "currentStock"),
            ("安全库存", "safetyStock"),
            ("库存状态", "status"),
        ],
    ),
    (
        "皮带信息表",
        &[
            ("内部ID", "id"),
            ("名称", "name"),
            ("适用机器", "machine"),
            ("安全库存", "safetyStock"),
            ("备注", "remark"),
        ],
    ),
    (
        "皮带入库记录",
        &[
            ("入库ID", "id"),
            ("皮带ID", "beltId"),
            ("入库数量", "quantity"),
            ("入库时间", "orderDate"),
            ("到货状态", "status"),
            ("备注", "remark"),
        ],
    ),
    (
        "皮带使用记录",
        &[
            ("使用ID", "id"),
            ("皮带ID", "beltId"),
            ("使用人", "user"),
            ("使用数量", "quantity"),
            ("使用时间", "useDate"),
            ("备注", "remark"),
        ],
    ),
    (
        "皮带库存汇总",
        &[
            ("皮带ID", "beltId"),
            ("名称", "name"),
            ("当前库存", "currentStock"),
            ("安全库存", "safetyStock"),
            ("库存状态", "status"),
        ],
    ),
    (
        "主模具信息表",
        &[
            ("内部ID", "id"),
            ("名称", "name"),
            ("孔径", "holeDiameter"),
            ("对应线材", "wireMaterial"),
            ("安全库存", "safetyStock"),
            ("备注", "remark"),
        ],
    ),
    (
        "主模具入库记录",
        &[
            ("入库ID", "id"),
            ("主模具ID", "mainMoldId"),
            ("入库数量", "quantity"),
            ("入库时间", "orderDate"),
            ("到货状态", "status"),
            ("备注", "remark"),
        ],
    ),
    (
        "主模具使用记录",
        &[
            ("使用ID", "id"),
            ("主模具ID", "mainMoldId"),
            ("使用人", "user"),
            ("使用数量", "quantity"),
            ("使用时间", "useDate"),
            ("备注", "remark"),
        ],
    ),
    (
        "主模具-线材关联",
        &[
            ("关联ID", "id"),
            ("主模具ID", "mainMoldId"),
            ("线材规格", "wireMaterial"),
            ("备注", "remark"),
        ],
    ),
    (
        "主模具库存汇总",
        &[
            ("主模具ID", "mainMoldId"),
            ("名称", "name"),
            ("当前库存", "currentStock"),
            ("安全库存", "safetyStock"),
            ("库存状态", "status"),
        ],
    ),
    (
        "剪刀信息表",
        &[
            ("内部ID", "id"),
            ("名称", "name"),
            ("口径", "diameter"),
            ("对应线材", "wireMaterial"),
            ("安全库存", "safetyStock"),
            ("备注", "remark"),
        ],
    ),
    (
        "剪刀入库记录",
        &[
            ("入库ID", "id"),
            ("剪刀ID", "scissorId"),
            ("入库数量", "quantity"),
            ("入库时间", "orderDate"),
            ("到货状态", "status"),
            ("备注", "remark"),
        ],
    ),
    (
        "剪刀使用记录",
        &[
            ("使用ID", "id"),
            ("剪刀ID", "scissorId"),
            ("使用人", "user"),
            ("使用数量", "quantity"),
            ("使用时间", "useDate"),
            ("备注", "remark"),
        ],
    ),
    (
        "剪刀-线材关联",
        &[
            ("关联ID", "id"),
            ("剪刀ID", "scissorId"),
            ("线材规格", "wireMaterial"),
            ("备注", "remark"),
        ],
    ),
    (
        "剪刀库存汇总",
        &[
            ("剪刀ID", "scissorId"),
            ("名称", "name"),
            ("当前库存", "currentStock"),
            ("安全库存", "safetyStock"),
            ("库存状态", "status"),
        ],
    ),
    (
        "上冲信息表",
        &[
            ("内部ID", "id"),
            ("名称", "name"),
            ("口径", "diameter"),
            ("对应线材", "wireMaterial"),
            ("安全库存", "safetyStock"),
            ("备注", "remark"),
        ],
    ),
    (
        "上冲入库记录",
        &[
            ("入库ID", "id"),
            ("上冲ID", "upperPunchId"),
            ("入库数量", "quantity"),
            ("入库时间", "orderDate"),
            ("到货状态", "status"),
            ("备注", "remark"),
        ],
    ),
    (
        "上冲使用记录",
        &[
            ("使用ID", "id"),
            ("上冲ID", "upperPunchId"),
            ("使用人", "user"),
            ("使用数量", "quantity"),
            ("使用时间", "useDate"),
            ("备注", "remark"),
        ],
    ),
    (
        "上冲-线材关联",
        &[
            ("关联ID", "id"),
            ("上冲ID", "upperPunchId"),
            ("线材规格", "wireMaterial"),
            ("备注", "remark"),
        ],
    ),
    (
        "上冲库存汇总",
        &[
            ("上冲ID", "upperPunchId"),
            ("名称", "name"),
            ("当前库存", "currentStock"),
            ("安全库存", "safetyStock"),
            ("库存状态", "status"),
        ],
    ),
];

/// 全写 → 简写：JMR M30 → 30R, JMR M30 特 → 30R特, JMP M40-5 → 40P-5,
/// JMT M60 D=14.5 → 60T D=14.5。无法识别的名称返回原样（与前端 punchName.ts toShortCode 对齐）。
/// 头型字母跟随输入大小写（字母本身有业务含义）。
pub fn to_short_code(full_name: &str) -> String {
    let raw = full_name.trim();
    let chars: Vec<char> = raw.chars().collect();
    if chars.len() < 2 {
        return raw.to_string();
    }
    // 定位「头型字母 M 数字」：前 2 个字符必须是 "JM"(大小写均可)，
    // 第 3 个字符是头型字母，其后为空格 + M + 数字。
    if chars.len() < 4 || !matches!(chars[0], 'J' | 'j') || !matches!(chars[1], 'M' | 'm') {
        return raw.to_string();
    }
    let letter = chars[2];
    if !matches!(letter, 'P' | 'B' | 'T' | 'F' | 'X' | 'R' | 'p' | 'b' | 't' | 'f' | 'x' | 'r') {
        return raw.to_string();
    }
    // chars[3] 应为空格（或直接 M），其后 M + 数字
    let mut idx = 3usize;
    if idx < chars.len() && chars[idx].is_whitespace() {
        idx += 1;
    }
    if idx >= chars.len() || !matches!(chars[idx], 'M' | 'm') {
        return raw.to_string();
    }
    idx += 1;
    if idx >= chars.len() || !chars[idx].is_ascii_digit() {
        return raw.to_string();
    }
    let num_start = idx;
    while idx < chars.len() && chars[idx].is_ascii_digit() {
        idx += 1;
    }
    let num: String = chars[num_start..idx].iter().collect();
    let tail: String = chars[idx..].iter().collect();
    let tail_trimmed = tail.trim();
    let head = format!("{}{}", num, letter.to_uppercase());
    if tail_trimmed.is_empty() {
        return head;
    }
    if tail_trimmed == "特" {
        return format!("{}特", head);
    }
    // 规格后缀（-5 等）连写；属性（D=14.5 等）空格分隔
    if tail_trimmed.starts_with('-')
        || tail_trimmed.starts_with('×')
        || tail_trimmed.starts_with('x')
        || tail_trimmed.starts_with('*')
    {
        format!("{}{}", head, tail_trimmed)
    } else {
        format!("{} {}", head, tail_trimmed)
    }
}

/// 生成单个分组的 Excel 工作簿字节（与桌面端 `excel.rs::export_group_xlsx` 完全一致）。
///
/// - `group_sheets`：本分组要导出的业务表名。
/// - `tables`：调用方提供各表行数据（key=表名，value=行）。螺丝规格表需额外提供
///   「冲头信息表」与「冲头-螺丝规格关联」用于冲头列（简写+全部关联+规格）。
pub fn build_group_workbook(
    group_sheets: &[&str],
    tables: &HashMap<String, Vec<HashMap<String, String>>>,
) -> Result<Vec<u8>, String> {
    build_group_workbook_with_images(group_sheets, tables, &HashMap::new())
}

/// 同 `build_group_workbook`，但可为「螺丝规格表」嵌入样品图。
/// `images`: 螺丝规格ID → 图片字节（JPEG/PNG）。仅桌面端导出使用；Web/WASM 入口仍走无图版本。
pub fn build_group_workbook_with_images(
    group_sheets: &[&str],
    tables: &HashMap<String, Vec<HashMap<String, String>>>,
    images: &HashMap<String, Vec<u8>>,
) -> Result<Vec<u8>, String> {
    use rust_xlsxwriter::{Color, Format, FormatAlign, FormatBorder, Image, Workbook};

    let mut workbook = Workbook::new();
    // 表头样式：深蓝底 + 白色加粗 + 居中 + 细边框
    let header_format = Format::new()
        .set_bold()
        .set_font_color(Color::White)
        .set_background_color(Color::RGB(0x2F5B9E))
        .set_align(FormatAlign::Center)
        .set_align(FormatAlign::VerticalCenter)
        .set_border(FormatBorder::Thin)
        .set_border_color(Color::RGB(0xB8C7E0));
    // 数据样式：居中 + 垂直居中 + 细边框；长文本自动换行
    let data_format = Format::new()
        .set_align(FormatAlign::Center)
        .set_align(FormatAlign::VerticalCenter)
        .set_text_wrap()
        .set_border(FormatBorder::Thin)
        .set_border_color(Color::RGB(0xD0D8E8));
    // 交替行样式：浅蓝底色（比白色明显一些，肉眼可辨）
    let alt_format = Format::new()
        .set_align(FormatAlign::Center)
        .set_align(FormatAlign::VerticalCenter)
        .set_text_wrap()
        .set_border(FormatBorder::Thin)
        .set_border_color(Color::RGB(0xD0D8E8))
        .set_background_color(Color::RGB(0xDEEBF7));

    for &sheet_name in group_sheets {
        let Some((_, cols)) = SHEETS.iter().find(|(name, _)| *name == sheet_name) else {
            continue;
        };
        let rows: Vec<HashMap<String, String>> = tables
            .get(sheet_name)
            .cloned()
            .unwrap_or_default();
        // 有样品图时：螺丝规格表导出在最前面多一列「样品图」（只影响导出，不改 SHEETS/DB 结构）。
        let with_images = sheet_name == "螺丝规格表" && !images.is_empty();
        let mut export_cols: Vec<(&str, &str)> = cols.to_vec();
        if with_images {
            export_cols.insert(0, ("样品图", "__sampleImage"));
        }
        let sheet = workbook
            .add_worksheet()
            .set_name(sheet_name)
            .map_err(|e| e.to_string())?;
        // 写入表头
        for (i, &(header, _)) in export_cols.iter().enumerate() {
            sheet
                .write_string_with_format(0, i as u16, header, &header_format)
                .map_err(|e| e.to_string())?;
        }
        // 表头行高
        sheet.set_row_height(0, 22).map_err(|e| e.to_string())?;
        // 螺丝规格表：冲头列导出 = 简写 + 全部关联冲头 + 规格（真源=关联表，主表 punch 仅存「无/空」）。
        // 需求：JMP M45（spec=14*25）+ JMP M45（spec=18*18）→ "45P 14*25、45P 18*18"。
        let punch_export_map: HashMap<String, String> = if sheet_name == "螺丝规格表" {
            let punches = tables.get("冲头信息表").cloned().unwrap_or_default();
            let rels = tables
                .get("冲头-螺丝规格关联")
                .cloned()
                .unwrap_or_default();
            let punch_by_id: HashMap<&str, &HashMap<String, String>> = punches
                .iter()
                .map(|p| (p.get("id").map(String::as_str).unwrap_or(""), p))
                .collect();
            let mut spec_ids: Vec<&str> = rels
                .iter()
                .map(|r| r.get("screwSpecId").map(String::as_str).unwrap_or(""))
                .collect();
            spec_ids.sort();
            spec_ids.dedup();
            let mut map = HashMap::new();
            for sid in spec_ids {
                let mut parts: Vec<String> = Vec::new();
                for rel in &rels {
                    if rel.get("screwSpecId").map(String::as_str) != Some(sid) {
                        continue;
                    }
                    let pid = rel.get("punchId").map(String::as_str).unwrap_or("");
                    if let Some(punch) = punch_by_id.get(pid) {
                        let name = punch.get("name").cloned().unwrap_or_default();
                        let spec = punch.get("spec").cloned().unwrap_or_default();
                        let mut seg = to_short_code(&name);
                        if !spec.trim().is_empty() {
                            seg.push(' ');
                            seg.push_str(spec.trim());
                        }
                        if !seg.is_empty() {
                            parts.push(seg);
                        }
                    }
                }
                if !parts.is_empty() {
                    map.insert(sid.to_string(), parts.join("、"));
                }
            }
            map
        } else {
            HashMap::new()
        };
        // 先写数据，再按内容自适应列宽
        let mut col_widths: Vec<u16> = export_cols
            .iter()
            .map(|(header, _)| header.chars().count() as u16 + 2)
            .collect();
        for (row_idx, row) in rows.iter().enumerate() {
            let fmt = if row_idx % 2 == 1 {
                &alt_format
            } else {
                &data_format
            };
            for (col_idx, &(_, key)) in export_cols.iter().enumerate() {
                // 螺丝规格表冲头列：用关联表计算的「简写+全部+规格」覆盖主表 punch。
                let value = if key == "__sampleImage" {
                    ""
                } else if sheet_name == "螺丝规格表" && key == "punch" {
                    punch_export_map
                        .get(row.get("id").map(String::as_str).unwrap_or(""))
                        .map(String::as_str)
                        .unwrap_or("")
                } else {
                    row.get(key).map(String::as_str).unwrap_or("")
                };
                sheet
                    .write_string_with_format((row_idx + 1) as u32, col_idx as u16, value, fmt)
                    .map_err(|e| e.to_string())?;
                // 按字符数（中文按 2 计）估算列宽，限制在 8~40
                let width = (value.chars().count() as u16)
                    .saturating_add(value.chars().filter(|c| !c.is_ascii()).count() as u16)
                    .min(40)
                    .max(8);
                if width > col_widths[col_idx] {
                    col_widths[col_idx] = width;
                }
            }
        }
        for (i, width) in col_widths.iter().enumerate() {
            sheet
                .set_column_width(i as u16, *width)
                .map_err(|e| e.to_string())?;
        }
        // 样品图列：设列宽/行高后把图片按单元格等比嵌入（第 0 列，数据从第 2 行起）。
        if with_images {
            sheet.set_column_width_pixels(0, 96).map_err(|e| e.to_string())?;
            for (row_idx, row) in rows.iter().enumerate() {
                let spec_id = row.get("id").map(String::as_str).unwrap_or("");
                let Some(bytes) = images.get(spec_id) else { continue };
                sheet
                    .set_row_height_pixels((row_idx + 1) as u32, 62)
                    .map_err(|e| e.to_string())?;
                let image = Image::new_from_buffer(bytes)
                    .map_err(|e| format!("读取样品图失败「{}」: {}", spec_id, e))?;
                sheet
                    .insert_image_fit_to_cell((row_idx + 1) as u32, 0, &image, true)
                    .map_err(|e| e.to_string())?;
            }
        }
        // 冻结首行
        sheet.set_freeze_panes(1, 0).map_err(|e| e.to_string())?;
    }
    let buffer = workbook
        .save_to_buffer()
        .map_err(|e| format!("生成 Excel 失败: {}", e))?;
    Ok(buffer)
}

/// 导出工作簿（JSON 输入 → xlsx 字节）。
/// Web（WASM）与 Tauri 通用：输入 `{ "group": [...], "tables": {...} }`。
pub fn build_group_workbook_json(input_json: &str) -> Result<Vec<u8>, String> {
    #[derive(serde::Deserialize)]
    struct ExportInput {
        group: Vec<String>,
        tables: HashMap<String, Vec<HashMap<String, String>>>,
    }
    let input: ExportInput =
        serde_json::from_str(input_json).map_err(|e| format!("解析导出参数失败: {}", e))?;
    let group: Vec<&str> = input.group.iter().map(String::as_str).collect();
    build_group_workbook(&group, &input.tables)
}

// ========== WASM 导出（仅 wasm32 编译时启用） ==========
#[cfg(target_arch = "wasm32")]
mod wasm_export {
    use wasm_bindgen::prelude::*;

    /// Web 端导出入口：输入 JSON `{ "group": [...], "tables": {...} }`，
    /// 返回 xlsx 二进制（wasm-bindgen 自动转为 Uint8Array）。
    #[wasm_bindgen]
    pub fn export_group_xlsx(input_json: &str) -> Result<Vec<u8>, JsValue> {
        super::build_group_workbook_json(input_json).map_err(|e| JsValue::from_str(&e))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn to_short_code_handles_jm_series() {
        assert_eq!(to_short_code("JMR M30"), "30R");
        assert_eq!(to_short_code("JMR M30 特"), "30R特");
        assert_eq!(to_short_code("JMP M26"), "26P");
        assert_eq!(to_short_code("JMP M40-5"), "40P-5");
        assert_eq!(to_short_code("JMT M60 D=14.5"), "60T D=14.5");
        assert_eq!(to_short_code("JMF M30 A122 M=3.7"), "30F A122 M=3.7");
        assert_eq!(to_short_code("7985 M3"), "7985 M3"); // 非 JM 系列原样
    }

    #[test]
    fn build_workbook_roundtrip() {
        let mut tables: HashMap<String, Vec<HashMap<String, String>>> = HashMap::new();
        tables.insert(
            "冲头信息表".to_string(),
            vec![{
                let mut m = HashMap::new();
                m.insert("id".to_string(), "CT0001".to_string());
                m.insert("name".to_string(), "JMP M26".to_string());
                m.insert("spec".to_string(), "14*25".to_string());
                m
            }],
        );
        tables.insert(
            "冲头-螺丝规格关联".to_string(),
            vec![{
                let mut m = HashMap::new();
                m.insert("id".to_string(), "GL0001".to_string());
                m.insert("punchId".to_string(), "CT0001".to_string());
                m.insert("screwSpecId".to_string(), "LS0001".to_string());
                m
            }],
        );
        tables.insert(
            "螺丝规格表".to_string(),
            vec![{
                let mut m = HashMap::new();
                m.insert("id".to_string(), "LS0001".to_string());
                m.insert("name".to_string(), "4.2 X 13".to_string());
                m
            }],
        );
        let bytes = build_group_workbook(&["螺丝规格表"], &tables).unwrap();
        // xlsx 是 zip 容器，最小体积显著大于 0，且以 PK\x03\x04 开头。
        assert!(bytes.len() > 1000);
        assert_eq!(&bytes[0..2], b"PK");
    }
}
