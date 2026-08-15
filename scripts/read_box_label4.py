import openpyxl

path = r"C:\Users\Administrator\Desktop\包装箱标签.xlsx"
out_path = r"C:\Users\Administrator\mold-management\box_label_dump2.txt"
wb = openpyxl.load_workbook(path, data_only=False)

ws = wb["4.2X13三价兰白"]
lines = []

# 打印设置
ps = ws.page_setup
lines.append("page_setup: paper=%s orient=%s scale=%s fitToW=%s fitToH=%s" % (
    ps.paperSize, ps.orientation, ps.scale, ps.fitToWidth, ps.fitToHeight))
lines.append("print_area: %s" % ws.print_area)
lines.append("print_title_rows: %s" % ws.print_title_rows)
margins = ws.page_margins
lines.append("margins: L=%s R=%s T=%s B=%s" % (margins.left, margins.right, margins.top, margins.bottom))

# 所有列宽（含 D/H/L 间距列）
lines.append("COL WIDTHS:")
for k, v in ws.column_dimensions.items():
    lines.append("  %s = %s" % (k, round(v.width, 2) if v.width else None))

# 批号和公司名是否合并了 A:C（还是单个单元格）？检查合并里有没有 A6:C6 等
# merged 里有 'A6:C6'?  看合并列表：有 'E6:G6' 但没有 'A6:C6'，但有 'A7:C7'?  让我列出前7行所有合并
lines.append("\nMERGED ROW1-8:")
for mc in ws.merged_cells.ranges:
    if mc.min_row <= 8 and mc.max_col <= 8:
        lines.append("  %s" % str(mc))

# 详细打印前 8 行 A-G 所有单元格（含 None 判断 border）
lines.append("\nDETAIL ROW1-8 A-G:")
for row in ws.iter_rows(min_row=1, max_row=8, max_col=7):
    for cell in row:
        b = cell.border
        info = "val=%r" % cell.value
        if cell.value is not None or (b.left.style or b.top.style):
            border = "L%s R%s T%s B%s" % (b.left.style or '-', b.right.style or '-', b.top.style or '-', b.bottom.style or '-')
            lines.append("  %s: %s | %s | font[sz=%s b=%s] | align[h=%s wrap=%s]" % (
                cell.coordinate, info, border, cell.font.size, int(cell.font.bold or 0),
                cell.alignment.horizontal, int(cell.alignment.wrap_text or 0)))

with open(out_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines))
print("written")
