import os
import re
import json
import openpyxl

desktop = os.path.expanduser("~\\Desktop")
src = os.path.join(desktop, "包装箱标签.xlsx")
wb = openpyxl.load_workbook(src, data_only=True)

def cv(ws, col, row):
    v = ws.cell(row=row, column=col).value
    return str(v).strip() if v is not None else ""

results = []
for sn in wb.sheetnames:
    ws = wb[sn]
    # 跳过纯空表
    if ws.max_row < 3:
        continue
    if "包装箱标识" in sn:
        if cv(ws, 1, 1) != "名称及规格":
            continue
        results.append({
            "source": sn,
            "type": "包装箱标识",
            "name_spec": cv(ws, 2, 1),
            "repo_no": cv(ws, 2, 2),
            "batch_no": cv(ws, 2, 3),
            "min_pack_qty": cv(ws, 2, 4),
            "inner_pack_qty": cv(ws, 2, 5),
            "pack_qty": cv(ws, 2, 6),
            "company": cv(ws, 1, 7) or "重庆超艺贸易有限公司",
        })
    else:
        # 通用合格证解析
        labels = {}
        for r in range(1, 9):
            for kc, vc in [(1, 2), (3, 4)]:
                key = cv(ws, kc, r)
                val = cv(ws, vc, r)
                if not key or not val:
                    continue
                kc2 = key.replace("：", ":").replace(" ", "")
                map_ = {
                    "名称:": "名称:", "品号:": "品号:", "规格:": "规格:", "数量:": "数量:",
                    "批号:": "批号:", "零件号:": "品号:", "产品名称": "名称:", "产品规格": "规格:",
                    "产品数量": "数量:", "生产批次": "批号:", "产品数量PCS": "数量:",
                }
                if kc2 in map_:
                    labels[map_[kc2]] = val
        # 名称:可能含 "数量：" 干扰，取最长
        name = labels.get("名称:", "")
        spec = labels.get("规格:", "")
        # 跳过 sheet 名即产品名的占位
        name_spec = f"{name} {spec}".strip() if name and spec else (name or spec or "")
        if not name_spec:
            continue
        company_raw = (cv(ws, 1, 5) or cv(ws, 1, 7) or cv(ws, 1, 8))
        # 清理干扰标签
        junk = ("名称:", "品号:", "规格:", "数量:", "批号:", "零件号:", "检验:", "产品数量", "名  称", "供应商名称", "供货类别", "特殊说明", "生产批次", "检验日期", "出厂日期")
        company = company_raw
        if company_raw in junk or not company_raw:
            company = "重庆超艺贸易有限公司"
        results.append({
            "source": sn,
            "type": "合格证",
            "name_spec": name_spec,
            "repo_no": labels.get("品号:", ""),
            "batch_no": labels.get("批号:", ""),
            "min_pack_qty": labels.get("数量:", ""),
            "inner_pack_qty": "",
            "pack_qty": labels.get("数量:", ""),
            "company": company,
        })

# 去重
seen = set()
unique = []
for r in results:
    key = (r["name_spec"], r["repo_no"])
    if key not in seen and r["name_spec"]:
        seen.add(key)
        unique.append(r)

# 按类型排序：包装箱标识优先
unique.sort(key=lambda r: (0 if r["type"] == "包装箱标识" else 1, r["source"]))

print(f"共 {len(unique)} 条\n")
for i, r in enumerate(unique, 1):
    print(f"[{i}] {r['source']} ({r['type']}) | {r['name_spec']} | 品号:{r['repo_no']} | 批号:{r['batch_no']} | 数量:{r['min_pack_qty']}")

out = os.path.join("c:/Users/Administrator/mold-management/src/views", "box_label_presets.json")
with open(out, "w", encoding="utf-8") as f:
    json.dump(unique, f, ensure_ascii=False, indent=2)
print(f"\n已保存 {len(unique)} 条到 {out}")
