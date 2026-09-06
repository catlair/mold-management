//! 业务唯一键与名称/尺寸归一化（防重复录入）。
//!
//! 单一真源：桌面端（`src-tauri/src/excel.rs`，原生调用）与 Web/移动端
//! （`shared/src/api/crud.ts`，wasm 调用 + TS 回退）共用同一份实现，
//! 消除此前「各端手抄归一化规则」的漂移风险。
//!
//! 规则（与 2026-09 版 excel.rs 完全一致，改动必须四端同步验证）：
//! - 冲头信息表唯一键 = 归一化冲头名 | 归一化规格 | 归一化材质
//! - 牙板信息表唯一键 = 归一化名称 | 归一化机型 | 归一化线径
//! 其余表无业务唯一键（返回 None / 空串）。

use std::collections::HashMap;

pub fn normalize_text(value: &str) -> String {
    value
        .chars()
        .flat_map(|ch| {
            let normalized = match ch {
                '\u{3000}' => ' ',
                '、' => ',',
                '\u{FF01}'..='\u{FF5E}' => char::from_u32(ch as u32 - 0xFEE0).unwrap_or(ch),
                _ => ch,
            };
            normalized.to_lowercase()
        })
        .filter(|ch| !ch.is_whitespace())
        .collect()
}

pub fn normalize_dimension(value: &str) -> String {
    let mut normalized = normalize_text(value)
        .replace('×', "x")
        .replace('＊', "x")
        .replace('*', "x")
        .replace('φ', "");

    for suffix in ["毫米", "mm"] {
        if normalized.ends_with(suffix) {
            normalized.truncate(normalized.len() - suffix.len());
            break;
        }
    }

    if let Ok(number) = normalized.parse::<f64>() {
        if number.is_finite() {
            return if number.fract() == 0.0 {
                format!("{}", number as i64)
            } else {
                let formatted = format!("{:.12}", number);
                formatted
                    .trim_end_matches('0')
                    .trim_end_matches('.')
                    .to_string()
            };
        }
    }

    normalized
}

pub fn normalize_punch_name(value: &str) -> String {
    let normalized = normalize_text(value);
    let chars: Vec<char> = normalized.chars().collect();
    let digit_count = chars.iter().take_while(|ch| ch.is_ascii_digit()).count();

    if digit_count > 0 && digit_count < chars.len() {
        let letter = chars[digit_count];
        if matches!(letter, 'p' | 'b' | 't' | 'f' | 'x' | 'r') {
            let suffix: String = chars[digit_count + 1..].iter().collect();
            if suffix.is_empty() || suffix == "特" {
                let number: String = chars[..digit_count].iter().collect();
                return format!("jm{}m{}{}", letter, number, suffix);
            }
        }
    }

    normalized
}

fn field<'a>(record: &'a HashMap<String, String>, key: &str) -> &'a str {
    record.get(key).map(String::as_str).unwrap_or("")
}

/// 业务唯一键：冲头信息表/牙板信息表返回归一化键，其余表返回 None。
pub fn business_unique_key(sheet_name: &str, record: &HashMap<String, String>) -> Option<String> {
    match sheet_name {
        "冲头信息表" => Some(
            [
                normalize_punch_name(field(record, "name")),
                normalize_dimension(field(record, "spec")),
                normalize_text(field(record, "material")),
            ]
            .join("|"),
        ),
        "牙板信息表" => Some(
            [
                normalize_text(field(record, "name")),
                normalize_text(field(record, "machineType")),
                normalize_dimension(field(record, "wireDiameter")),
            ]
            .join("|"),
        ),
        _ => None,
    }
}

/// JSON 入参版（供 WASM/TS 侧调用）：record 为字段-值对象，返回归一化键或空串（无唯一键）。
pub fn business_unique_key_json(sheet_name: &str, record_json: &str) -> Result<String, String> {
    let record: HashMap<String, String> =
        serde_json::from_str(record_json).map_err(|e| e.to_string())?;
    Ok(business_unique_key(sheet_name, &record).unwrap_or_default())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn punch_name_short_forms_normalize_to_full() {
        assert_eq!(normalize_punch_name("26P"), "jmpm26");
        assert_eq!(normalize_punch_name("JMP M26"), "jmpm26");
        assert_eq!(normalize_punch_name("80p特"), "jmpm80特");
        // 带定制属性后缀不是简写，原样归一化
        // 全名含空格也被 normalize_text 去空白：jmfm30a122（与桌面端实现一致）
        assert_eq!(normalize_punch_name("JMF M30 A122"), "jmfm30a122");
    }

    #[test]
    fn dimension_normalizes_units_and_symbols() {
        assert_eq!(normalize_dimension("12×15"), "12x15");
        assert_eq!(normalize_dimension("14.50mm"), "14.5");
        assert_eq!(normalize_dimension("Φ3"), "3");
    }

    #[test]
    fn unique_key_same_punch_different_material_differs() {
        let a = record(&[("name", "26P"), ("spec", "12*15"), ("material", "SKH51")]);
        let b = record(&[("name", "JMP M26"), ("spec", "12×15"), ("material", "skh51")]);
        assert_eq!(
            business_unique_key("冲头信息表", &a),
            business_unique_key("冲头信息表", &b)
        );
        let c = record(&[("name", "26P"), ("spec", "12*15"), ("material", "M2")]);
        assert_ne!(
            business_unique_key("冲头信息表", &a),
            business_unique_key("冲头信息表", &c)
        );
    }

    #[test]
    fn tables_without_unique_key_return_none() {
        let r = record(&[("id", "LS0001")]);
        assert!(business_unique_key("螺丝规格表", &r).is_none());
    }

    fn record(pairs: &[(&str, &str)]) -> HashMap<String, String> {
        pairs
            .iter()
            .map(|(k, v)| (k.to_string(), v.to_string()))
            .collect()
    }
}
