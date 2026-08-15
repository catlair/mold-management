import openpyxl

path = r"C:\Users\Administrator\Desktop\包装箱标签.xlsx"
out_path = r"C:\Users\Administrator\mold-management\box_label_dump.txt"
wb = openpyxl.load_workbook(path, data_only=False)

lines = []
lines.append("SHEETS (%d):" % len(wb.sheetnames))
for i, name in enumerate(wb.sheetnames):
    lines.append("  [%d] %s" % (i, name))

# 定位目标 sheet：包含 "包装箱标识" 或 "4.2X13" 且有 "兰白"
target = None
for name in wb.sheetnames:
    if "包装" in name or "标识" in name or ("4.2X13" in name and "兰白" in name):
        target = name
        break

lines.append("\nTARGET SHEET: %r" % target)
if target:
    ws = wb[target]
    lines.append("dims=%s max_row=%s max_col=%s" % (ws.dimensions, ws.max_row, ws.max_column))
    lines.append("MERGED: %s" % [str(r) for r in ws.merged_cells.ranges])
    widths = {k: round(v.width, 2) for k, v in ws.column_dimensions.items() if v.width}
    lines.append("COL WIDTHS: %s" % widths)
    heights = {k: round(v.height, 2) for k, v in ws.row_dimensions.items() if v.height}
    lines.append("ROW HEIGHTS: %s" % heights)
    lines.append("CELLS:")
    for row in ws.iter_rows(min_row=1, max_row=ws.max_row, max_col=ws.max_column):
        for cell in row:
            if cell.value is not None:
                b = cell.border
                border = "L:%s R:%s T:%s B:%s" % (b.left.style or '-', b.right.style or '-', b.top.style or '-', b.bottom.style or '-')
                fill = None
                if cell.fill and cell.fill.patternType:
                    try:
                        fill = cell.fill.start_color.rgb
                    except Exception:
                        fill = str(cell.fill.start_color)
                font = "sz=%s b=%s" % (cell.font.size, int(cell.font.bold or 0))
                align = "h=%s v=%s wrap=%s" % (cell.alignment.horizontal, cell.alignment.vertical, int(cell.alignment.wrap_text or 0))
                lines.append("  %s: val=%r | %s | fill=%s | font[%s] | align[%s]" % (cell.coordinate, cell.value, border, fill, font, align))

with open(out_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines))
print("written")
