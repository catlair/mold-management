#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""修复螺丝规格表 punch/die 字段与关联表的一致性（数据库级别）。
策略：对 punch/die 字段有值、但关联表缺少对应关联行的螺丝记录，
在冲头/牙板信息表中按名称匹配找到 ID，插入缺失的关联行。
修复前自动备份数据库。
"""
import sqlite3
import re
import shutil
import sys

DB = r"C:\Users\Administrator\mold-management\tool\remote.db"
BACKUP_SUFFIX = ".before_fix.bak"

def q(name):
    return '"' + name.replace('"', '""') + '"'

def next_id(cur, table, id_col, prefix):
    """生成下一个关联 ID，格式：前缀 + 4 位数字（如 GL0047）。"""
    max_num = 0
    for (val,) in cur.execute("SELECT " + q(id_col) + " FROM " + q(table)):
        m = re.match(r"^%s(\d+)$" % re.escape(prefix), val or "")
        if m:
            n = int(m.group(1))
            if n > max_num:
                max_num = n
    return "%s%04d" % (prefix, max_num + 1)

def find_punch_id(cur, value):
    """在冲头信息表按名称匹配。先精确，再试简写（取名称），返回 id 或 None。"""
    value = value.strip()
    row = cur.execute("SELECT id FROM " + q('冲头信息表') + " WHERE name = ?",
                      (value,)).fetchone()
    if row:
        return row[0]
    return None

def find_die_id(cur, value):
    """在牙板信息表按名称匹配。die 字段可能是 '名称 机型 线径'，取第一段。"""
    value = value.strip()
    row = cur.execute("SELECT id FROM " + q('牙板信息表') + " WHERE name = ?",
                      (value,)).fetchone()
    if row:
        return row[0]
    first = value.split()[0]
    row = cur.execute("SELECT id FROM " + q('牙板信息表') + " WHERE name = ?",
                      (first,)).fetchone()
    if row:
        return row[0]
    return None

def repair(db_path, dry_run=False):
    print("===== REPAIR DB: " + db_path + (" (DRY RUN)" if dry_run else "") + " =====")
    if not db_path or not shutil.os.path.exists(db_path):
        print("  DB file not found, skip")
        return

    # 备份（非 dry-run 时）
    backup_path = db_path + BACKUP_SUFFIX
    if not dry_run:
        shutil.copy2(db_path, backup_path)
        print("  backup -> " + backup_path)

    conn = sqlite3.connect(db_path)
    cur = conn.cursor()

    # 螺丝规格表全部记录
    screws = cur.execute("SELECT id, punch, die FROM " + q('螺丝规格表')).fetchall()
    print("  screw rows: " + str(len(screws)))

    # 已有关联的螺丝ID
    punch_linked = set(r[0] for r in cur.execute(
        "SELECT DISTINCT screwSpecId FROM " + q('冲头-螺丝规格关联')))
    die_linked = set(r[0] for r in cur.execute(
        "SELECT DISTINCT screwSpecId FROM " + q('牙板-螺丝规格关联')))

    punch_inserts = []  # (punchId, screwSpecId)
    punch_orphans = []  # (screwId, punch值) 名称找不到
    die_inserts = []
    die_orphans = []

    for sid, punch, die in screws:
        if punch and punch.strip() and punch.strip() != '无' and sid not in punch_linked:
            pid = find_punch_id(cur, punch)
            if pid:
                punch_inserts.append((pid, sid))
            else:
                punch_orphans.append((sid, punch))
        if die and die.strip() and die.strip() != '无' and sid not in die_linked:
            did = find_die_id(cur, die)
            if did:
                die_inserts.append((did, sid))
            else:
                die_orphans.append((sid, die))

    print("  punch link to insert: " + str(len(punch_inserts)))
    for pid, sid in punch_inserts:
        print("    + punchId=%s screwSpecId=%s" % (pid, sid))
    print("  punch orphans (no name match): " + str(len(punch_orphans)))
    for sid, val in punch_orphans:
        print("    ! screwId=%s punch='%s'" % (sid, val))

    print("  die link to insert: " + str(len(die_inserts)))
    for did, sid in die_inserts:
        print("    + dieId=%s screwSpecId=%s" % (did, sid))
    print("  die orphans (no name match): " + str(len(die_orphans)))
    for sid, val in die_orphans:
        print("    ! screwId=%s die='%s'" % (sid, val))

    if dry_run:
        conn.close()
        return

    # 插入冲头关联
    for pid, sid in punch_inserts:
        lid = next_id(cur, '冲头-螺丝规格关联', 'id', 'GL')
        cur.execute(
            "INSERT INTO " + q('冲头-螺丝规格关联') + " (id, punchId, screwSpecId, remark) "
            "VALUES (?, ?, ?, ?)", (lid, pid, sid, None))
        print("  inserted " + lid + ": punchId=" + pid + " screwSpecId=" + sid)

    # 插入牙板关联
    for did, sid in die_inserts:
        lid = next_id(cur, '牙板-螺丝规格关联', 'id', 'YL')
        cur.execute(
            "INSERT INTO " + q('牙板-螺丝规格关联') + " (id, dieId, screwSpecId, remark) "
            "VALUES (?, ?, ?, ?)", (lid, did, sid, None))
        print("  inserted " + lid + ": dieId=" + did + " screwSpecId=" + sid)

    conn.commit()

    # 验证
    punch_linked_after = set(r[0] for r in cur.execute(
        "SELECT DISTINCT screwSpecId FROM " + q('冲头-螺丝规格关联')))
    die_linked_after = set(r[0] for r in cur.execute(
        "SELECT DISTINCT screwSpecId FROM " + q('牙板-螺丝规格关联')))
    punch_remaining = [sid for sid, p, d in screws
                       if p and p.strip() and p.strip() != '无' and sid not in punch_linked_after]
    die_remaining = [sid for sid, p, d in screws
                     if d and d.strip() and d.strip() != '无' and sid not in die_linked_after]
    print("  verify: punch still missing=" + str(len(punch_remaining))
          + " die still missing=" + str(len(die_remaining)))
    conn.close()

if __name__ == '__main__':
    dry = "--dry-run" in sys.argv
    repair(DB, dry_run=dry)
