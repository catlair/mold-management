#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""分析螺丝规格表 punch/die 字段与关联表的数据一致性。
找出：螺丝 punch/die 字段有值，但冲头/牙板关联表中缺少对应关联行的异常记录。
"""
import sqlite3
import sys

def q(name):
    return '"' + name.replace('"', '""') + '"'

def analyze(db_path):
    print("===== DB: " + db_path + " =====")
    try:
        conn = sqlite3.connect(db_path)
        cur = conn.cursor()
    except Exception as e:
        print("  open fail: " + str(e))
        return

    tables = [r[0] for r in cur.execute(
        "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name")]
    print("  tables: " + ",".join(tables))

    if '螺丝规格表' not in tables:
        print("  no screw table")
        conn.close()
        return

    rows = cur.execute(
        "SELECT id, name, punch, die FROM " + q('螺丝规格表')
    ).fetchall()
    print("  screw rows: " + str(len(rows)))

    punch_linked = set(r[0] for r in cur.execute(
        "SELECT DISTINCT screwSpecId FROM " + q('冲头-螺丝规格关联')))
    die_linked = set(r[0] for r in cur.execute(
        "SELECT DISTINCT screwSpecId FROM " + q('牙板-螺丝规格关联')))

    punch_names = {}
    if '冲头信息表' in tables:
        for pid, pname in cur.execute("SELECT id, name FROM " + q('冲头信息表')):
            if pname:
                punch_names[pname] = pid
    die_names = {}
    if '牙板信息表' in tables:
        for did, dname in cur.execute("SELECT id, name FROM " + q('牙板信息表')):
            if dname:
                die_names[dname] = did

    print("  punchInfo names: " + str(len(punch_names)))
    print("  dieInfo names: " + str(len(die_names)))

    punch_missing = 0
    die_missing = 0
    punch_no_match = 0
    die_no_match = 0
    examples = []
    for sid, sname, punch, die in rows:
        if punch and punch.strip() and punch.strip() != '无' and sid not in punch_linked:
            punch_missing += 1
            m = punch.strip() in punch_names
            if not m:
                punch_no_match += 1
            if len(examples) < 20:
                examples.append(('P', sid, sname, punch, m))
        if die and die.strip() and die.strip() != '无' and sid not in die_linked:
            die_missing += 1
            first = die.strip().split()[0] if die.strip() else ''
            m = die.strip() in die_names or first in die_names
            if not m:
                die_no_match += 1
            if len(examples) < 40:
                examples.append(('D', sid, sname, die, m))

    print("  >>> punch has value but NO link: " + str(punch_missing)
          + " (no name match: " + str(punch_no_match) + ")")
    print("  >>> die has value but NO link: " + str(die_missing)
          + " (no name match: " + str(die_no_match) + ")")
    print("  examples (type,screwId,screwName,value,matched):")
    for t, sid, sname, val, m in examples:
        print("    %s | %s | %s | '%s' | match=%s" % (t, sid, sname, val, m))

    conn.close()

if __name__ == '__main__':
    paths = sys.argv[1:] or [
        r"C:\Users\Administrator\mold-management\data\mold-data.db",
        r"C:\Users\Administrator\mold-management\tool\remote.db",
    ]
    for p in paths:
        analyze(p)
