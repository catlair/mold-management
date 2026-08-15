import os
import openpyxl

desktop = os.path.expanduser("~\\Desktop")
src = os.path.join(desktop, "包装箱标签.xlsx")
wb = openpyxl.load_workbook(src, data_only=True)

# 分析成都江明和部分合格证 sheet 的完整结构
targets = ["成都江明余哥", "成都江明余哥 4.2x13", "6170M6", "金宏3.9X13", "3x10三价彩"]
for sn in targets:
    if sn not in wb.sheetnames:
        continue
    ws = wb[sn]
    print(f"===== {sn} (rows={ws.max_row}, cols={ws.max_column}) =====")
    for row in ws.iter_rows(min_row=1, max_row=min(ws.max_row, 12)):
        vals = []
        for c in row:
            if c.value is not None:
                v = str(c.value).replace("\n", "\\n")
                if len(v) > 25:
                    v = v[:25] + "..."
                vals.append(f"{c.coordinate}={v}")
        if vals:
            print(f"  {vals}")
    print()
