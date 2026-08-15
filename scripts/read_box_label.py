import openpyxl
import sys

path = r"C:\Users\Administrator\Desktop\包装箱标签.xlsx"
wb = openpyxl.load_workbook(path, data_only=False)

print("Sheets:", wb.sheetnames)
for ws in wb.worksheets:
    print("\n" + "=" * 70)
    print(f"SHEET: {ws.title}  dims={ws.dimensions} max_row={ws.max_row} max_col={ws.max_column}")
    print("Merged cells:", list(ws.merged_cells.ranges)[:40])
    # 列宽
    widths = {}
    for col, dim in ws.column_dimensions.items():
        if dim.width:
            widths[col] = round(dim.width, 1)
    print("Column widths:", widths)
    # 行高
    heights = {}
    for row, dim in ws.row_dimensions.items():
        if dim.height:
            heights[row] = round(dim.height, 1)
    print("Row heights:", heights)

    # 打印每个有内容的单元格 + 样式
    print("Cells:")
    for row in ws.iter_rows(min_row=1, max_row=min(ws.max_row, 40), max_col=min(ws.max_column, 12)):
        for cell in row:
            if cell.value is not None or (cell.border.left.style or cell.border.top.style):
                border = f"L:{cell.border.left.style or '-'}|R:{cell.border.right.style or '-'}|T:{cell.border.top.style or '-'}|B:{cell.border.bottom.style or '-'}"
                fill = cell.fill.start_color.rgb if cell.fill and cell.fill.patternType else None
                font = f"sz={cell.font.size},b={int(cell.font.bold or 0)}"
                align = f"h={cell.alignment.horizontal},v={cell.alignment.vertical},wrap={int(cell.alignment.wrap_text or 0)}"
                print(f"  {cell.coordinate}: value={repr(cell.value)} | {border} | fill={fill} | font[{font}] | align[{align}]")
