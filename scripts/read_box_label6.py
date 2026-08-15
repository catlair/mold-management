import openpyxl

path = r"C:\Users\Administrator\Desktop\包装箱标签.xlsx"
out_path = r"C:\Users\Administrator\mold-management\box_label_dump4.txt"
wb = openpyxl.load_workbook(path, data_only=False)

lines = []
for name in wb.sheetnames:
    if "4.2X13三价兰白" in name:
        lines.append("=== SHEET: %r ===" % name)
        ws = wb[name]
        lines.append("dims=%s max_row=%s max_col=%s" % (ws.dimensions, ws.max_row, ws.max_column))
        # 打印前8行 A-G 结构
        lines.append("ROW1-8 A-G:")
        for row in ws.iter_rows(min_row=1, max_row=8, max_col=7):
            for cell in row:
                if cell.value is not None:
                    b = cell.border
                    border = "L%s R%s T%s B%s" % (b.left.style or '-', b.right.style or '-', b.top.style or '-', b.bottom.style or '-')
                    lines.append("  %s: val=%r | %s | sz=%s b=%s wrap=%s h=%s" % (
                        cell.coordinate, cell.value, border, cell.font.size, int(cell.font.bold or 0),
                        int(cell.alignment.wrap_text or 0), cell.alignment.horizontal))
        # 合并
        lines.append("MERGED row1-8:")
        for mc in ws.merged_cells.ranges:
            if mc.min_row <= 8 and mc.max_row <= 8:
                lines.append("  %s" % str(mc))
        # 合格证起始行
        hz = []
        for row in ws.iter_rows(min_row=1, max_row=ws.max_row, max_col=1):
            for cell in row:
                if cell.value == "合格证":
                    hz.append(cell.row)
        lines.append("合格证 rows: %s" % hz)
        # 列宽
        lines.append("COL WIDTHS: %s" % {k: round(v.width,2) if v.width else None for k,v in ws.column_dimensions.items()})

with open(out_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines))
print("written")
