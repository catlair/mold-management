import openpyxl
import sys

path = r"C:\Users\Administrator\Desktop\包装箱标签.xlsx"
wb = openpyxl.load_workbook(path, data_only=False)

# 列出所有 sheet 名，输出为 unicode 转义，避免终端编码问题
out = []
for name in wb.sheetnames:
    out.append(repr(name))
print("SHEETS:", ", ".join(out))
