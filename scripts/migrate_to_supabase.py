#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""将现有 SQLite 数据迁移到 Supabase Postgres。

用法：
  set SUPABASE_URL=https://xxxx.supabase.co
  set SUPABASE_SERVICE_KEY=eyJ...
  python scripts/migrate_to_supabase.py [sqlite_db_path] [--dry-run]

说明：
  * 表名从中文映射为英文（与 supabase/schema.sql 一致）
  * 列名与 SQLite 完全一致（camelCase），零重命名
  * 通过 PostgREST upsert（Prefer: resolution=merge-duplicates）
  * 迁移后初始化 id_sequences，使全局序号从现有最大值之后继续
"""
import json
import os
import re
import sqlite3
import sys
import urllib.request
import urllib.error

# Windows 控制台默认 GBK，改为 UTF-8 避免打印中文/特殊字符崩溃
if hasattr(sys.stdout, "reconfigure"):
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

# 中文表名 -> 英文表名（与 supabase/schema.sql 一致）
TABLE_MAP = {
    "螺丝规格表": "screw_spec",
    "冲头信息表": "punch_info",
    "冲头入库记录": "punch_in",
    "冲头领用记录": "punch_out",
    "冲头-螺丝规格关联": "punch_screw_rel",
    "冲头库存汇总": "punch_stock",
    "牙板信息表": "die_info",
    "牙板入库记录": "die_in",
    "牙板领用记录": "die_out",
    "牙板-螺丝规格关联": "die_screw_rel",
    "牙板库存汇总": "die_stock",
    "皮带信息表": "belt_info",
    "皮带入库记录": "belt_in",
    "皮带使用记录": "belt_usage",
    "皮带库存汇总": "belt_stock",
    "主模具信息表": "main_mold_info",
    "主模具入库记录": "main_mold_in",
    "主模具使用记录": "main_mold_usage",
    "主模具-线材关联": "main_mold_wire_rel",
    "主模具库存汇总": "main_mold_stock",
    "剪刀信息表": "scissor_info",
    "剪刀入库记录": "scissor_in",
    "剪刀使用记录": "scissor_usage",
    "剪刀-线材关联": "scissor_wire_rel",
    "剪刀库存汇总": "scissor_stock",
    "上冲信息表": "upper_punch_info",
    "上冲入库记录": "upper_punch_in",
    "上冲使用记录": "upper_punch_usage",
    "上冲-线材关联": "upper_punch_wire_rel",
    "上冲库存汇总": "upper_punch_stock",
}

# 每类业务的 ID 前缀 -> id_sequences 的 seq_name + prefix
SEQUENCE_DEFS = [
    ("screw", "LS", "螺丝规格表"),
    ("punch", "CT", "冲头信息表"),
    ("punch_in", "GR", "冲头入库记录"),
    ("punch_out", "LY", "冲头领用记录"),
    ("punch_rel", "GL", "冲头-螺丝规格关联"),
    ("die", "YB", "牙板信息表"),
    ("die_in", "YG", "牙板入库记录"),
    ("die_out", "YD", "牙板领用记录"),
    ("die_rel", "YL", "牙板-螺丝规格关联"),
    ("belt", "PD", "皮带信息表"),
    ("main_mold", "ZM", "主模具信息表"),
    ("scissor", "JD", "剪刀信息表"),
    ("upper_punch", "SC", "上冲信息表"),
]


def _dev_lines():
    dev = r"C:\Users\Administrator\mold-management\.dev"
    if os.path.exists(dev):
        with open(dev, encoding="utf-8", errors="ignore") as f:
            return [l.strip() for l in f]
    return []


def supabase_url():
    u = os.environ.get("SUPABASE_URL")
    if not u:
        for line in _dev_lines():
            if line.startswith("SUPABASE_URL="):
                return line.split("=", 1)[1]
    return u


def supabase_key():
    # 优先 service key（后端全权），兼容 secret key
    for env in ("SUPABASE_SERVICE_KEY", "SUPABASE_SECRET_KEY"):
        k = os.environ.get(env)
        if k:
            return k
    for line in _dev_lines():
        if line.startswith("SUPABASE_SERVICE_KEY="):
            return line.split("=", 1)[1]
        if line.startswith("SUPABASE_SECRET_KEY="):
            return line.split("=", 1)[1]
    return None


def upsert(table, rows):
    if not rows:
        return
    url = supabase_url().rstrip("/") + "/rest/v1/" + table
    data = json.dumps(rows).encode("utf-8")
    req = urllib.request.Request(url, data=data, method="POST")
    req.add_header("apikey", supabase_key())
    req.add_header("Authorization", "Bearer " + supabase_key())
    req.add_header("Content-Type", "application/json")
    req.add_header("Prefer", "resolution=merge-duplicates,return=minimal")
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.status
    except urllib.error.HTTPError as e:
        print("    UPSERT ERROR %s: %s" % (e.code, e.read().decode("utf-8", "ignore")[:300]))
        raise


def migrate(sqlite_path, dry_run=False):
    if (not supabase_url() or not supabase_key()) and not dry_run:
        print("ERROR: 未设置 SUPABASE_URL / SUPABASE_SERVICE_KEY")
        print("  方式1: set SUPABASE_URL=... & set SUPABASE_SERVICE_KEY=...")
        print("  方式2: 在 .dev 文件添加 SUPABASE_URL= 与 SUPABASE_SERVICE_KEY= 行")
        sys.exit(1)

    conn = sqlite3.connect(sqlite_path)
    conn.text_factory = str
    cur = conn.cursor()
    all_tables = [r[0] for r in cur.execute(
        "SELECT name FROM sqlite_master WHERE type='table'")]

    print("== 开始迁移: %s %s ==" % (sqlite_path, "(DRY RUN)" if dry_run else ""))
    total_rows = 0
    migrated = {}
    for cn, en in TABLE_MAP.items():
        if cn not in all_tables:
            print("  [跳过] %s -> %s（SQLite 无此表）" % (cn, en))
            continue
        cols = [r[1] for r in cur.execute('PRAGMA table_info("%s")' % cn)]
        rows = cur.execute('SELECT * FROM "%s"' % cn).fetchall()
        dict_rows = []
        for r in rows:
            d = {}
            for i, c in enumerate(cols):
                d[c] = r[i]
            # 统一补充 updated_at（增量同步时间戳）
            d["updated_at"] = None  # 由 DB 默认 now() 填充，不显式传
            dict_rows.append(d)
        migrated[en] = dict_rows
        total_rows += len(dict_rows)
        print("  [读取] %s -> %s : %d 行" % (cn, en, len(dict_rows)))

    print("== 共 %d 行待写入 ==" % total_rows)
    if dry_run:
        # 打印抽样数据
        for en in migrated:
            rows = migrated[en]
            if rows:
                print("  示例 %s[0]: %s" % (en, rows[0]))
        conn.close()
        return

    # 按顺序 upsert（信息表在前，便于后续引用一致性）
    order = ["screw_spec", "punch_info", "punch_in", "punch_out", "punch_screw_rel",
             "die_info", "die_in", "die_out", "die_screw_rel",
             "belt_info", "belt_in", "belt_usage",
             "main_mold_info", "main_mold_in", "main_mold_usage",
             "main_mold_wire_rel",
             "scissor_info", "scissor_in", "scissor_usage", "scissor_wire_rel",
             "upper_punch_info", "upper_punch_in", "upper_punch_usage",
             "upper_punch_wire_rel", "punch_stock", "die_stock", "belt_stock",
             "main_mold_stock", "scissor_stock", "upper_punch_stock"]
    # 去重保留实际存在的表
    seen = set()
    ordered_en = [t for t in order if (t in migrated and not (t in seen or seen.add(t)))]
    for t in migrated:
        if t not in seen:
            ordered_en.append(t)

    failed = []
    for en in ordered_en:
        rows = migrated[en]
        if not rows:
            continue
        try:
            # 分批，每批 100 行
            for i in range(0, len(rows), 100):
                batch = rows[i:i + 100]
                # 去掉 updated_at None 字段，让 DB 用默认值
                for r in batch:
                    r.pop("updated_at", None)
                upsert(en, batch)
            print("  [上传] %s : %d 行 ✓" % (en, len(rows)))
        except Exception as e:
            failed.append(en)
            print("  [失败] %s : %s" % (en, e))

    # 初始化序列起点
    init_seq(cur, conn, dry_run)

    if failed:
        print("== 部分表失败: %s ==" % ", ".join(failed))
    else:
        print("== 迁移完成 ✓ ==")
    conn.close()


def init_seq(cur, conn, dry_run):
    """初始化 id_sequences：根据现有最大序号 +1，保证后续全局唯一。"""
    print("== 初始化全局序列 ==")
    for seq_name, prefix, cn in SEQUENCE_DEFS:
        if cn not in [r[0] for r in cur.execute(
                "SELECT name FROM sqlite_master WHERE type='table'")]:
            continue
        rows = cur.execute('SELECT "id" FROM "%s"' % cn).fetchall()
        max_num = 0
        for (rid,) in rows:
            m = re.match(r"^%s(\d+)$" % re.escape(prefix), rid or "")
            if m:
                n = int(m.group(1))
                if n > max_num:
                    max_num = n
        next_num = max_num + 1
        print("  %s (%s): 现有最大 %d -> next %d"
              % (seq_name, prefix, max_num, next_num))
        if not dry_run:
            payload = [{"seq_name": seq_name, "prefix": prefix, "next_num": next_num}]
            upsert("id_sequences", payload)


if __name__ == '__main__':
    dry = "--dry-run" in sys.argv
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    db = args[0] if args else r"C:\Users\Administrator\mold-management\tool\remote.db"
    migrate(db, dry_run=dry)
