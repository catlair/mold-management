//! 螺丝样品图：独立于附件的一张缩略样品图（一规格一张）。
//!
//! 存储：SQLite 表「螺丝样品图表」（SHEETS 单一真源），`dataUrl` 存缩过的图片 base64
//! （不透明图 → JPEG；带透明通道的 PNG/WEBP → PNG，保留透明）。
//! 不落附件目录、不进附件索引；备份 / 完整数据包走 SQLite 快照自然包含。
//! Excel 导出时由 excel.rs 解码 dataUrl 交给 core 嵌图（不把 base64 文本导出）。

use crate::{db, excel, log};
use base64::Engine;
use chrono::Local;
use rusqlite::OptionalExtension;
use std::collections::HashMap;
use std::io::Cursor;

const SHEET: &str = "螺丝样品图表";
const SCREW_SHEET: &str = "螺丝规格表";
const ID_PREFIX: &str = "YP";
const MAX_SOURCE_BYTES: u64 = 30 * 1024 * 1024;
/// 样品图缩略边长上限（px）：打印 12mm 足够清晰，同时把体积压到几十 KB。
const MAX_SIDE: u32 = 480;
const JPEG_QUALITY: u8 = 82;

/// 把源图片压成缩略 data URL（最长边 ≤ MAX_SIDE，只缩不放）。
/// 带透明通道的图保留 PNG（不丢透明）；不透明的图仍压成 JPEG（体积小）。
fn encode_sample_image(source_path: &str) -> Result<(String, String, u64), String> {
    let source = std::path::Path::new(source_path);
    if !source.is_file() {
        return Err("所选图片不存在".to_string());
    }
    let meta = std::fs::metadata(source).map_err(|e| format!("读取图片信息失败: {e}"))?;
    if meta.len() > MAX_SOURCE_BYTES {
        return Err("样品图不能超过 30MB".to_string());
    }
    let img = image::open(source)
        .map_err(|_| "无法读取图片，请选择 PNG/JPG/WEBP/BMP 图片".to_string())?;
    if img.width() == 0 || img.height() == 0 {
        return Err("图片尺寸无效".to_string());
    }
    let resized = if img.width() > MAX_SIDE || img.height() > MAX_SIDE {
        img.resize(MAX_SIDE, MAX_SIDE, image::imageops::FilterType::Lanczos3)
    } else {
        img
    };
    let rgba = resized.to_rgba8();
    // 有透明像素 → 保留 PNG（之前统一转 JPEG 会把透明通道丢掉/合成白底）；
    // 不透明图仍走 JPEG（体积更小）。
    let has_alpha = rgba.pixels().any(|p| p[3] < 255);
    if has_alpha {
        let mut buf: Vec<u8> = Vec::new();
        let mut cursor = Cursor::new(&mut buf);
        image::DynamicImage::ImageRgba8(rgba)
            .write_to(&mut cursor, image::ImageFormat::Png)
            .map_err(|e| format!("压缩样品图失败: {e}"))?;
        let data_url = format!(
            "data:image/png;base64,{}",
            base64::engine::general_purpose::STANDARD.encode(&buf)
        );
        return Ok((data_url, "image/png".to_string(), buf.len() as u64));
    }
    // 不透明：合成到白底（反正没有透明），再转 RGB8 编码 JPEG。
    let mut rgb = image::RgbImage::new(rgba.width(), rgba.height());
    for (x, y, p) in rgba.enumerate_pixels() {
        rgb.put_pixel(x, y, image::Rgb([p[0], p[1], p[2]]));
    }
    let mut buf: Vec<u8> = Vec::new();
    let mut cursor = Cursor::new(&mut buf);
    let mut encoder = image::codecs::jpeg::JpegEncoder::new_with_quality(&mut cursor, JPEG_QUALITY);
    encoder
        .encode_image(&rgb)
        .map_err(|e| format!("压缩样品图失败: {e}"))?;
    let data_url = format!(
        "data:image/jpeg;base64,{}",
        base64::engine::general_purpose::STANDARD.encode(&buf)
    );
    Ok((data_url, "image/jpeg".to_string(), buf.len() as u64))
}

fn row_to_json(row: &HashMap<String, String>) -> serde_json::Value {
    serde_json::to_value(row).unwrap_or(serde_json::Value::Null)
}

/// 设置/更换某螺丝规格的样品图（upsert：一规格一行）。
pub fn set(
    data_file_path: &str,
    screw_spec_id: &str,
    source_path: &str,
) -> Result<serde_json::Value, String> {
    if screw_spec_id.trim().is_empty() {
        return Err("请先保存螺丝规格，再设置样品图".to_string());
    }
    let exists = excel::get_by_id(data_file_path, SCREW_SHEET, screw_spec_id)?.is_some();
    if !exists {
        return Err("螺丝规格不存在，无法设置样品图".to_string());
    }
    let (data_url, mime_type, size) = encode_sample_image(source_path)?;

    let conn = db::connect(data_file_path)?;
    let existing_id: Option<String> = conn
        .query_row(
            "SELECT id FROM \"螺丝样品图表\" WHERE screwSpecId = ?1 LIMIT 1",
            rusqlite::params![screw_spec_id],
            |row| row.get(0),
        )
        .optional()
        .map_err(|e| format!("查询样品图失败: {e}"))?;
    let now = Local::now().format("%Y-%m-%d %H:%M:%S").to_string();
    let mut row: HashMap<String, String> = HashMap::new();
    row.insert("screwSpecId".to_string(), screw_spec_id.to_string());
    row.insert("dataUrl".to_string(), data_url);
    row.insert("mimeType".to_string(), mime_type);
    row.insert("size".to_string(), size.to_string());
    row.insert("updatedAt".to_string(), now);

    let id = match existing_id {
        Some(id) => {
            row.insert("id".to_string(), id.clone());
            db::update_row(&conn, SHEET, &id, &row)?;
            id
        }
        None => {
            let next = db::max_sequential_id(&conn, SHEET, ID_PREFIX).unwrap_or(0) + 1;
            let id = format!("{}{:04}", ID_PREFIX, next);
            row.insert("id".to_string(), id.clone());
            db::insert_row(&conn, SHEET, &row)?;
            id
        }
    };
    let _ = log::log_operation(
        &conn,
        SHEET,
        "update",
        &id,
        &format!("设置螺丝样品图：{}", screw_spec_id),
    );
    let saved = db::get_by_id(&conn, SHEET, &id)?
        .ok_or_else(|| "样品图保存后读取失败".to_string())?;
    Ok(row_to_json(&saved))
}

/// 取某螺丝规格的样品图（无则 None）。
pub fn get_by_spec(
    data_file_path: &str,
    screw_spec_id: &str,
) -> Result<Option<serde_json::Value>, String> {
    let conn = db::connect(data_file_path)?;
    let rows = db::get_all(&conn, SHEET)?;
    Ok(rows
        .into_iter()
        .find(|r| r.get("screwSpecId").map(String::as_str) == Some(screw_spec_id))
        .map(|r| row_to_json(&r)))
}

/// 全部样品图（打印时一次性取 data URL）。
pub fn list_all(data_file_path: &str) -> Result<Vec<serde_json::Value>, String> {
    let conn = db::connect(data_file_path)?;
    let rows = db::get_all(&conn, SHEET)?;
    Ok(rows.iter().map(row_to_json).collect())
}

/// 删除某螺丝规格的样品图。返回是否删除了行。
pub fn delete_by_spec(data_file_path: &str, screw_spec_id: &str) -> Result<bool, String> {
    let conn = db::connect(data_file_path)?;
    let rows = db::get_all(&conn, SHEET)?;
    let ids: Vec<String> = rows
        .iter()
        .filter(|r| r.get("screwSpecId").map(String::as_str) == Some(screw_spec_id))
        .filter_map(|r| r.get("id").cloned())
        .collect();
    let mut removed = false;
    for id in ids {
        if db::delete_row(&conn, SHEET, &id)? {
            removed = true;
        }
    }
    if removed {
        let _ = log::log_operation(
            &conn,
            SHEET,
            "delete",
            screw_spec_id,
            &format!("删除螺丝样品图：{}", screw_spec_id),
        );
    }
    Ok(removed)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_png(tag: &str, width: u32, height: u32) -> String {
        let path = std::env::temp_dir().join(format!(
            "mold-sample-{}-{}.png",
            tag,
            uuid::Uuid::new_v4().simple()
        ));
        let img = image::RgbaImage::from_fn(width, height, |x, y| {
            image::Rgba([(x % 256) as u8, (y % 256) as u8, 120, 255])
        });
        img.save(&path).unwrap();
        path.to_string_lossy().to_string()
    }

    fn temp_db(tag: &str) -> String {
        std::env::temp_dir()
            .join(format!(
                "mold-sample-db-{}-{}.db",
                tag,
                uuid::Uuid::new_v4().simple()
            ))
            .to_string_lossy()
            .to_string()
    }

    fn seed_spec(db_path: &str, id: &str) {
        let conn = db::connect(db_path).unwrap();
        db::init_schema(&conn).unwrap();
        let mut row = HashMap::new();
        row.insert("id".to_string(), id.to_string());
        row.insert("name".to_string(), "M3x8".to_string());
        db::insert_row(&conn, "螺丝规格表", &row).unwrap();
    }

    #[test]
    fn set_creates_one_row_per_spec_and_upserts() {
        let db_path = temp_db("set");
        seed_spec(&db_path, "LS0001");
        let png = temp_png("set", 900, 600);
        let saved = set(&db_path, "LS0001", &png).unwrap();
        assert_eq!(saved["id"], "YP0001");
        assert!(saved["dataUrl"].as_str().unwrap().starts_with("data:image/jpeg;base64,"));
        // 同规格再次设置 → 覆盖同一行，不新增
        let saved2 = set(&db_path, "LS0001", &png).unwrap();
        assert_eq!(saved2["id"], "YP0001");
        let conn = db::connect(&db_path).unwrap();
        assert_eq!(db::get_all(&conn, "螺丝样品图表").unwrap().len(), 1);
        // 另一规格 → 新行 YP0002
        seed_spec(&db_path, "LS0002");
        let saved3 = set(&db_path, "LS0002", &png).unwrap();
        assert_eq!(saved3["id"], "YP0002");
        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(&png);
    }

    #[test]
    fn set_rejects_missing_spec_and_delete_removes_row() {
        let db_path = temp_db("del");
        seed_spec(&db_path, "LS0001");
        let png = temp_png("del", 300, 200);
        assert!(set(&db_path, "LS9999", &png).is_err());
        set(&db_path, "LS0001", &png).unwrap();
        assert!(delete_by_spec(&db_path, "LS0001").unwrap());
        assert!(get_by_spec(&db_path, "LS0001").unwrap().is_none());
        assert!(!delete_by_spec(&db_path, "LS0001").unwrap());
        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(&png);
    }

    #[test]
    fn sample_image_is_downscaled_to_max_side() {
        let db_path = temp_db("size");
        seed_spec(&db_path, "LS0001");
        let png = temp_png("size", 1200, 800);
        let saved = set(&db_path, "LS0001", &png).unwrap();
        let data_url = saved["dataUrl"].as_str().unwrap();
        let b64 = data_url.split_once(',').unwrap().1;
        let bytes = base64::engine::general_purpose::STANDARD.decode(b64).unwrap();
        let img = image::load_from_memory(&bytes).unwrap();
        assert!(img.width() <= MAX_SIDE && img.height() <= MAX_SIDE);
        assert_eq!(img.width(), MAX_SIDE);
        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(&png);
    }

    #[test]
    fn png_with_alpha_keeps_transparency() {
        let db_path = temp_db("alpha");
        seed_spec(&db_path, "LS0001");
        let path = std::env::temp_dir().join(format!(
            "mold-sample-alpha-{}.png",
            uuid::Uuid::new_v4().simple()
        ));
        let img = image::RgbaImage::from_fn(120, 80, |x, _y| {
            if x < 60 {
                image::Rgba([200, 50, 50, 0])
            } else {
                image::Rgba([50, 200, 50, 255])
            }
        });
        img.save(&path).unwrap();
        let saved = set(&db_path, "LS0001", &path.to_string_lossy()).unwrap();
        let data_url = saved["dataUrl"].as_str().unwrap();
        assert!(data_url.starts_with("data:image/png;base64,"));
        assert_eq!(saved["mimeType"].as_str(), Some("image/png"));
        let b64 = data_url.split_once(',').unwrap().1;
        let bytes = base64::engine::general_purpose::STANDARD.decode(b64).unwrap();
        let decoded = image::load_from_memory(&bytes).unwrap();
        assert!(decoded.color().has_alpha());
        let rgba = decoded.to_rgba8();
        assert_eq!(rgba.get_pixel(10, 10)[3], 0);
        assert_eq!(rgba.get_pixel(100, 10)[3], 255);
        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(&path);
    }
}
