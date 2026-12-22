#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""云端数据快照备份：把 Supabase 全部业务表导出为 JSON 快照。

双保险策略：
  云端数据（Supabase）是双端真源。此脚本把云端全部业务表导出为 JSON 快照，
  存到 data/backups/supabase/，用于在云端数据被误操作/损坏时回滚。
  建议通过 Windows 计划任务或 .codebuddy 定时任务定期执行（如每天一次）。

用法：
  python scripts/backup_supabase.py            # 导出全部业务表快照
  python scripts/backup_supabase.py --keep 30  # 保留最近 30 份（默认 30）
  python scripts/backup_supabase.py --restore data/backups/supabase/<快照目录>
                                              # 从指定快照恢复云端（谨慎！）

快照目录结构：
  data/backups/supabase/20260815_120000/
    manifest.json   # 元信息：时间、表数、行数、SHA256
    <英文表名>.json # 每张表一文件（camelCase 列名，与 PostgREST 一致）
"""
import json
import os
import sys
import time
import hashlib
import shutil
import urllib.request
import urllib.error

TOKEN = os.environ.get("SUPABASE_ACCESS_TOKEN", "")
if not TOKEN:
    dev = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".dev")
    if os.path.exists(dev):
        for line in open(dev, encoding="utf-8", errors="ignore"):
            line = line.strip()
            if line.startswith("SUPABASE_ACCESS_TOKEN="):
                TOKEN = line.split("=", 1)[1]
if not TOKEN:
    raise SystemExit("缺少 SUPABASE_ACCESS_TOKEN，请通过环境变量或 .dev 提供")

REF = "xdujtbamwdvayishwzqi"
BASE = "https://api.supabase.com"
BACKUP_ROOT = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data", "backups", "supabase"
)

# 需备份的业务表（不含 id_sequences 等系统表；快照恢复时序列需单独对齐）
BUSINESS_TABLES = [
    "screw_spec", "punch_info", "punch_in", "punch_out", "punch_screw_rel", "punch_stock",
    "die_info", "die_in", "die_out", "die_screw_rel", "die_stock",
    "belt_info", "belt_in", "belt_usage", "belt_stock",
    "main_mold_info", "main_mold_in", "main_mold_usage", "main_mold_wire_rel", "main_mold_stock",
    "scissor_info", "scissor_in", "scissor_usage", "scissor_wire_rel", "scissor_stock",
    "upper_punch_info", "upper_punch_in", "upper_punch_usage", "upper_punch_wire_rel", "upper_punch_stock",
    "agent_chat_messages", "agent_knowledge", "agent_memory",
    "recent_orders",
]


def call(sql):
    r = urllib.request.Request(
        BASE + "/v1/projects/%s/database/query" % REF,
        method="POST",
        data=json.dumps({"query": sql}).encode(),
    )
    r.add_header("Authorization", "Bearer " + TOKEN)
    r.add_header("Content-Type", "application/json")
    r.add_header("Accept", "application/json")
    r.add_header("User-Agent", "Mozilla/5.0")
    try:
        resp = urllib.request.urlopen(r, timeout=120)
        return json.loads(resp.read().decode("utf-8", "ignore"))
    except urllib.error.HTTPError as e:
        raise SystemExit("SQL ERROR %s: %s" % (e.code, e.read().decode("utf-8", "ignore")[:500]))


def backup_all(keep=30):
    stamp = time.strftime("%Y%m%d_%H%M%S")
    out_dir = os.path.join(BACKUP_ROOT, stamp)
    os.makedirs(out_dir, exist_ok=True)
    manifest = {
        "created_at": stamp,
        "ref": REF,
        "tables": {},
        "total_rows": 0,
        "sha256": {},
    }
    for table in BUSINESS_TABLES:
        rows = call('SELECT * FROM public."%s"' % table)
        path = os.path.join(out_dir, table + ".json")
        with open(path, "w", encoding="utf-8") as f:
            json.dump(rows, f, ensure_ascii=False)
        manifest["tables"][table] = len(rows)
        manifest["total_rows"] += len(rows)
        manifest.setdefault("columns", {})[table] = _union_columns(rows)
        digest = hashlib.sha256(json.dumps(rows, ensure_ascii=False, sort_keys=True).encode()).hexdigest()
        manifest["sha256"][table] = digest
        print("  %-24s %6d 行" % (table, len(rows)))
    with open(os.path.join(out_dir, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
    print("已备份到: %s（共 %d 表 %d 行）" % (out_dir, len(BUSINESS_TABLES), manifest["total_rows"]))

    # 清理旧快照，只保留最近 keep 份
    all_dirs = sorted(
        [d for d in os.listdir(BACKUP_ROOT) if os.path.isdir(os.path.join(BACKUP_ROOT, d)) and d != stamp],
        reverse=True,
    )
    for old in all_dirs[keep - 1:]:
        shutil.rmtree(os.path.join(BACKUP_ROOT, old), ignore_errors=True)
        print("清理旧快照: %s" % old)


def _quote_ident(name):
    """按 PostgreSQL 标识符规则转义（双引号包裹，内部双引号翻倍）。"""
    return '"' + str(name).replace('"', '""') + '"'


def _quote_literal(value):
    """标准 SQL 字符串字面量转义：None→NULL，布尔/数字按字面，其余单引号包裹且 ' 翻倍。"""
    if value is None:
        return "NULL"
    if isinstance(value, bool):
        return "TRUE" if value else "FALSE"
    if isinstance(value, (int, float)):
        return str(value)
    text = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False)
    return "'" + text.replace("'", "''") + "'"


def _union_columns(rows):
    """取所有行键的并集（保持首次出现顺序），避免仅凭首行定列导致漏列/丢列。"""
    cols = []
    seen = set()
    for row in rows:
        for k in row.keys():
            if k not in seen:
                seen.add(k)
                cols.append(k)
    return cols


def restore(snapshot_path, dry_run=False):
    """从快照恢复云端（整表替换，谨慎）。

    改进（v0.2.2）：
      * 整段恢复在单个 DO 事务块内执行，任意一行失败即整体回滚，避免半恢复状态。
      * 值转义改用 _quote_literal（标准 SQL 字面量，正确处理单引号/布尔/数字），
        替代原先脆弱的 str(v).replace("'","''")。
      * 新增 --dry-run：只统计并列出各表将恢复的行数，不写入云端。
      * 恢复前先对照 manifest 校验各表 JSON 的 SHA256 摘要，损坏/被篡改即整体中止，
        且全部校验通过之前不会出现覆盖确认提示。
      * INSERT 列集取该表全部行键的并集并与 manifest 记录的列集比对，
        不一致即中止；个别行缺列时警告并按 NULL 补齐。
    """
    if not os.path.isdir(snapshot_path):
        raise SystemExit("快照目录不存在: %s" % snapshot_path)
    manifest_path = os.path.join(snapshot_path, "manifest.json")
    if not os.path.exists(manifest_path):
        raise SystemExit("快照缺少 manifest.json")
    manifest = json.load(open(manifest_path, encoding="utf-8"))
    recorded_sha = manifest.get("sha256") or {}
    recorded_cols = manifest.get("columns") or {}

    # 第一遍：校验摘要与列集，收集全部问题后再决定是否继续（不边查边写 SQL）。
    tables_data = {}
    errors = []
    for table in BUSINESS_TABLES:
        json_path = os.path.join(snapshot_path, table + ".json")
        if not os.path.exists(json_path):
            print("  跳过（无快照文件）: %s" % table)
            continue
        try:
            rows = json.load(open(json_path, encoding="utf-8"))
        except ValueError as e:
            errors.append("%s: 快照文件损坏无法解析（%s）" % (table, e))
            continue
        actual = hashlib.sha256(
            json.dumps(rows, ensure_ascii=False, sort_keys=True).encode()
        ).hexdigest()
        expect = recorded_sha.get(table)
        if expect is not None and expect != actual:
            errors.append(
                "%s: SHA256 校验失败（manifest %s… / 实际 %s…），文件可能被篡改或损坏"
                % (table, str(expect)[:12], actual[:12])
            )
            continue
        cols = _union_columns(rows)
        expect_cols = recorded_cols.get(table)
        if expect_cols is not None and sorted(expect_cols) != sorted(cols):
            errors.append(
                "%s: 列集与 manifest 记录不一致（manifest: %s / 实际并集: %s）"
                % (table, sorted(expect_cols), sorted(cols))
            )
            continue
        tables_data[table] = (rows, cols)

    if errors:
        print("快照校验失败，共 %d 处问题，已中止（未写入云端）：" % len(errors))
        for e in errors:
            print("  - %s" % e)
        raise SystemExit(1)

    blocks = []
    total = 0
    for table in BUSINESS_TABLES:
        if table not in tables_data:
            continue
        rows, cols = tables_data[table]
        total += len(rows)
        if not rows:
            blocks.append("DELETE FROM public.%s;" % _quote_ident(table))
            continue
        missing_rows = [i for i, row in enumerate(rows) if any(c not in row for c in cols)]
        if missing_rows:
            miss = sorted({c for i in missing_rows for c in cols if c not in rows[i]})
            print(
                "  警告: 表 %s 有 %d 行缺少列 [%s]，缺失值将按 NULL 恢复"
                % (table, len(missing_rows), ",".join(miss))
            )
        col_list = ",".join(_quote_ident(c) for c in cols)
        val_rows = []
        for row in rows:
            vals = [_quote_literal(row.get(c)) for c in cols]
            val_rows.append("(" + ",".join(vals) + ")")
        blocks.append(
            "DELETE FROM public.%s; INSERT INTO public.%s (%s) VALUES %s;"
            % (_quote_ident(table), _quote_ident(table), col_list, ",".join(val_rows))
        )

    print("恢复目标：%s（%d 表 %d 行）" % (os.path.basename(snapshot_path), len(blocks), total))
    if dry_run:
        print("[DRY-RUN] 未写入云端，各表将恢复行数：")
        for table in BUSINESS_TABLES:
            if table in tables_data and tables_data[table][0]:
                print("  %-24s %6d 行" % (table, len(tables_data[table][0])))
        return

    confirm = input("确认覆盖云端全部业务表？输入 YES 继续: ")
    if confirm.strip() != "YES":
        print("已取消")
        return

    sql = "DO $$\nBEGIN\n" + "\n".join(blocks) + "\nEXCEPTION WHEN OTHERS THEN RAISE; END $$;"
    try:
        call(sql)
        print("恢复完成（事务已提交）。注意：id_sequences 未恢复，请运行 scripts/fix_id_sequences.sql 对齐序列。")
    except SystemExit:
        print("恢复失败：事务已回滚（DO 块异常整体回滚，云端数据未被修改）。")
        raise


if __name__ == "__main__":
    args = sys.argv[1:]
    if args and args[0] == "--restore":
        if len(args) < 2:
            raise SystemExit("用法: python scripts/backup_supabase.py --restore [--dry-run] <快照目录>")
        dry_run = "--dry-run" in args
        target = args[1] if args[1] != "--dry-run" else (args[2] if len(args) > 2 else "")
        if not target:
            raise SystemExit("用法: python scripts/backup_supabase.py --restore [--dry-run] <快照目录>")
        restore(target, dry_run=dry_run)
    else:
        keep = 30
        if args and args[0] == "--keep" and len(args) > 1:
            keep = int(args[1])
        backup_all(keep=keep)
