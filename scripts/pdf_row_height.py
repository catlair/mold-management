import os
import pdfplumber

desktop = os.path.expanduser("~\\Desktop")

for name in ["打印预览.pdf", "打印预览2.pdf"]:
    src = os.path.join(desktop, name)
    print(f"===== {name} =====")
    with pdfplumber.open(src) as pdf:
        page = pdf.pages[0]
        tables = page.find_tables()
        t = tables[0]
        x0, top, x1, bottom = t.bbox
        print(f"表格 bbox: top={top:.1f} bottom={bottom:.1f} 总高={bottom-top:.1f}")
        for ri, row in enumerate(t.rows):
            cells = row.cells
            texts = []
            for cell in cells:
                if cell is None:
                    texts.append("(merged)")
                else:
                    tx = page.crop(cell).extract_text() or ""
                    texts.append(tx.replace("\n", "/"))
            # 行高
            row_bottom = max(c[3] for c in cells if c)
            row_top = min(c[1] for c in cells if c)
            print(f"  行{ri}: top={row_top:.1f} bottom={row_bottom:.1f} 高={row_bottom-row_top:.1f} | {texts}")
    print()
