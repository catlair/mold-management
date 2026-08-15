import openpyxl

path = r"C:\Users\Administrator\Desktop\包装箱标签.xlsx"
out_path = r"C:\Users\Administrator\mold-management\box_label_dump3.txt"
wb = openpyxl.load_workbook(path, data_only=False)

ws = wb["4.2X13三价兰白"]
lines = []

# 找出所有含"合格证"的行，以及"批号"行，看垂直布局
lines.append("合格证 rows:")
for row in ws.iter_rows(min_row=1, max_row=ws.max_row, max_col=1):
    for cell in row:
        if cell.value == "合格证":
            lines.append("  row %s, A%s:%s" % (cell.row, cell.row, cell.value))

lines.append("\n每个标签块的起始行（合格证所在行）:")
hz = []
for row in ws.iter_rows(min_row=1, max_row=ws.max_row, max_col=1):
    for cell in row:
        if cell.value == "合格证":
            hz.append(cell.row)
for r in hz:
    lines.append("  block starts at row %d, next at %d (step %d)" % (r, r+7 if r+7 in [x for x in hz] else r, 7))

lines.append("\n批号值（A列）:")
for row in ws.iter_rows(min_row=1, max_row=ws.max_row, max_col=1):
    for cell in row:
        if isinstance(cell.value, str) and cell.value.startswith("批号"):
            lines.append("  %s: %r" % (cell.coordinate, cell.value))

lines.append("\n数量值（B列，数字）:")
seen = set()
for row in ws.iter_rows(min_row=1, max_row=ws.max_row, min_col=2, max_col=2):
    for cell in row:
        if cell.value is not None and cell.value not in seen:
            seen.add(cell.value)
            lines.append("  %s: %r" % (cell.coordinate, cell.value))

lines.append("\n品号值（B列）:")
seen2 = set()
for row in ws.iter_rows(min_row=1, max_row=ws.max_row, min_col=2, max_col=2):
    for cell in row:
        if cell.value is not None and isinstance(cell.value, str) and cell.value not in seen2:
            seen2.add(cell.value)
            lines.append("  %s: %r" % (cell.coordinate, cell.value))

lines.append("\n公司名:")
seen3 = set()
for row in ws.iter_rows(min_row=1, max_row=ws.max_row, min_col=1, max_col=1):
    for cell in row:
        if cell.value and "公司" in str(cell.value) and cell.value not in seen3:
            seen3.add(cell.value)
            lines.append("  %s: %r" % (cell.coordinate, cell.value))

with open(out_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines))
print("written")
