import os
import pdfplumber

desktop = os.path.expanduser("~\\Desktop")
src = os.path.join(desktop, "打印预览2.pdf")

with pdfplumber.open(src) as pdf:
    page = pdf.pages[0]
    tables = page.find_tables()
    print(f"表格数: {len(tables)}")
    xs = []
    ys = []
    for t in tables:
        x0, top, x1, bottom = t.bbox
        xs.append(x0)
        xs.append(x1)
        ys.append(top)
        ys.append(bottom)
    xs = sorted(set(round(v, 1) for v in xs))
    ys = sorted(set(round(v, 1) for v in ys))
    print("唯一左/右边界 x:", xs)
    print("唯一上/下边界 y:", ys)

    # 计算列间距和行间距
    print("\n水平边界差(左边界到相邻右边界):")
    for i in range(0, len(xs), 2):
        if i + 3 < len(xs):
            print(f"  标签{i//2+1} 宽={xs[i+1]-xs[i]:.1f} | 间距(到下一个标签)={xs[i+2]-xs[i+1]:.1f}")
    print("\n垂直边界差:")
    for i in range(0, len(ys), 2):
        if i + 3 < len(ys):
            print(f"  标签{i//2+1} 高={ys[i+1]-ys[i]:.1f} | 间距(到下一个标签)={ys[i+2]-ys[i+1]:.1f}")
