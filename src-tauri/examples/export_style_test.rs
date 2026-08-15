use rust_xlsxwriter::{Format, FormatAlign, FormatBorder, Workbook, Color};

fn main() {
    let mut workbook = Workbook::new();
    let sheet = workbook.add_worksheet().set_name("测试").unwrap();
    let header_format = Format::new()
        .set_bold()
        .set_font_color(Color::White)
        .set_background_color(Color::RGB(0x2F5B9E))
        .set_align(FormatAlign::Center)
        .set_align(FormatAlign::VerticalCenter)
        .set_border(FormatBorder::Thin)
        .set_border_color(Color::RGB(0xB8C7E0));
    let data_format = Format::new()
        .set_align(FormatAlign::Center)
        .set_align(FormatAlign::VerticalCenter)
        .set_text_wrap()
        .set_border(FormatBorder::Thin)
        .set_border_color(Color::RGB(0xD0D8E8));
    let alt_format = Format::new()
        .set_align(FormatAlign::Center)
        .set_align(FormatAlign::VerticalCenter)
        .set_text_wrap()
        .set_border(FormatBorder::Thin)
        .set_border_color(Color::RGB(0xD0D8E8))
        .set_background_color(Color::RGB(0xF3F7FC));
    sheet.write_string_with_format(0, 0, "名称", &header_format).unwrap();
    sheet.write_string_with_format(0, 1, "头型", &header_format).unwrap();
    sheet.set_row_height(0, 22).unwrap();
    sheet.write_string_with_format(1, 0, "M3×8", &data_format).unwrap();
    sheet.write_string_with_format(1, 1, "P形", &data_format).unwrap();
    sheet.write_string_with_format(2, 0, "M4×10", &alt_format).unwrap();
    sheet.write_string_with_format(2, 1, "B形", &alt_format).unwrap();
    sheet.set_column_width(0, 12).unwrap();
    sheet.set_freeze_panes(1, 0).unwrap();
    workbook.save("C:/Users/Administrator/mold-management/outputs/export_style_test.xlsx").unwrap();
    println!("saved");
}
