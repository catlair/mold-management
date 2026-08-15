import openpyxl

path = r"C:\Users\Administrator\Desktop\包装箱标签.xlsx"
out_path = r"C:\Users\Administrator\mold-management\box_label_dump5.txt"
wb = openpyxl.load_workbook(path, data_only=False)

ws = wb["4.2X13三价兰白包装箱标识 "]
lines = []

lines.append("dims=%s max_row=%s max_col=%s" % (ws.dimensions, ws.max_row, ws.max_column))
lines.append("ALL MERGED:")
for mc in ws.merged_cells.ranges:
    lines.append("  %s" % str(mc))

lines.append("\nCOL WIDTHS:")
for k, v in ws.column_dimensions.items():
    lines.append("  %s = %s" % (k, round(v.width, 2) if v.width else None))

lines.append("\nROW HEIGHTS:")
for k, v in ws.row_dimensions.items():
    if v.height:
        lines.append("  row%s = %s" % (k, round(v.height, 2)))

lines.append("\nALL CELLS:")
for row in ws.iter_rows(min_row=1, max_row=ws.max_row, max_col=ws.max_column):
    for cell in row:
        if cell.value is not None:
            b = cell.border
            border = "L%s R%s T%s B%s" % (b.left.style or '-', b.right.style or '-', b.top.style or '-', b.bottom.style or '-')
            lines.append("  %s: val=%r | %s | sz=%s b=%s wrap=%s h=%s v=%s" % (
                cell.coordinate, cell.value, border, cell.font.size, int(cell.font.bold or 0),
                int(cell.alignment.wrap_text or 0), cell.alignment.horizontal, cell.alignment.vertical))

# 图片（二维码）
lines.append("\nIMAGES:")
for img in ws._images:
    lines.append("  anchor=%s" % (getattr(img, "anchor", None)))

lines.append("\n打印设置: paper=%s orient=%s scale=%s" % (ws.page_setup.paperSize, ws.page_setup.orientation, ws.page_setup.scale))
m = ws.page_margins
lines.append("margins: L=%s R=%s T=%s B=%s" % (m.left, m.right, m.top, m.bottom))

with open(out_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines))
print("written")
