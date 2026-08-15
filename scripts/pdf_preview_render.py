import os
import pypdfium2 as pdfium

desktop = os.path.expanduser("~\\Desktop")
out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "_pdf_previews")
os.makedirs(out_dir, exist_ok=True)

for name in ["打印预览.pdf", "打印预览2.pdf"]:
    src = os.path.join(desktop, name)
    pdf = pdfium.PdfDocument(src)
    for i, page in enumerate(pdf):
        bitmap = page.render(scale=2.2)
        img = bitmap.to_pil()
        out = os.path.join(out_dir, f"{name[:-4]}_p{i+1}.png")
        img.save(out)
        print(out)
    pdf.close()
