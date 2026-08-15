import os
import openpyxl

desktop = os.path.expanduser("~\\Desktop")
src = os.path.join(desktop, "包装箱标签.xlsx")

wb = openpyxl.load_workbook(src, data_only=True)

# 只分析「包装箱标识」相关的 sheet
targets = [sn for sn in wb.sheetnames if "包装箱标识" in sn]
print("包装箱标识 sheets:", targets)
print()

for sn in targets:
    ws = wb[sn]
    print(f"===== {sn} (rows={ws.max_row}) =====")
    for row in ws.iter_rows(min_row=1, max_row=min(ws.max_row, 20)):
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
