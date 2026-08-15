import os
import pdfplumber

desktop = os.path.expanduser("~\\Desktop")

for name in ["打印预览.pdf", "打印预览2.pdf"]:
    src = os.path.join(desktop, name)
    print(f"===== {name} =====")
    with pdfplumber.open(src) as pdf:
        page = pdf.pages[0]
        # 1) 图片边界
        print("\n图片对象:")
        for im in page.images:
            print(f"  x0={im['x0']:.1f} top={im['top']:.1f} x1={im['x1']:.1f} bottom={im['bottom']:.1f} 宽={im['x1']-im['x0']:.1f} 高={im['bottom']-im['top']:.1f}")
        # 2) 所有横向线 top
        lines = page.lines or []
        h_lines = sorted(set(round(l["top"],1) for l in lines if abs(l["x0"]-l["x1"]) > abs(l["top"]-l["bottom"])))
        print("\n横向分隔线 top:", h_lines[:20])
        # 3) 第一行标签的文字 x 范围（每行分组）
        words = page.extract_words()
        # 找出包含"名称及规格"的行
        rows = {}
        for w in words:
            key = round(w["top"])
            rows.setdefault(key, []).append(w)
        print("\n文字行(前10行):")
        for key in sorted(rows)[:10]:
            ws = sorted(rows[key], key=lambda x: x["x0"])
            print(f"  top={key}: " + " | ".join(f"{w['text']}({w['x0']:.0f}~{w['x1']:.0f})" for w in ws))
    print()
