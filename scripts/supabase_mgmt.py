#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""通过 Supabase Management API 执行 SQL 建表/查询。

用法：
  python supabase_mgmt.py info            # 项目信息
  python supabase_mgmt.py exec <sql文件>  # 执行 SQL 文件
  python supabase_mgmt.py query "<sql>"   # 执行查询
"""
import json
import sys
import os
import urllib.request
import urllib.error

# Management API token 经环境变量 SUPABASE_ACCESS_TOKEN 注入（不入源码）。
# 用法：set SUPABASE_ACCESS_TOKEN=sbp_xxx  后运行本脚本。
TOKEN = os.environ.get("SUPABASE_ACCESS_TOKEN", "")
if not TOKEN:
    # 回退读取 .dev（gitignore，不入库）
    dev = r"C:\Users\Administrator\mold-management\.dev"
    if os.path.exists(dev):
        for line in open(dev, encoding="utf-8", errors="ignore"):
            line = line.strip()
            if line.startswith("SUPABASE_ACCESS_TOKEN="):
                TOKEN = line.split("=", 1)[1]
if not TOKEN:
    raise SystemExit("缺少 SUPABASE_ACCESS_TOKEN，请通过环境变量或 .dev 提供")
REF = "xdujtbamwdvayishwzqi"
BASE = "https://api.supabase.com"

def call(method, path, body=None):
    r = urllib.request.Request(BASE + path, method=method)
    r.add_header("Authorization", "Bearer " + TOKEN)
    r.add_header("Content-Type", "application/json")
    r.add_header("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
                               "AppleWebKit/537.36 (KHTML, like Gecko) "
                               "Chrome/126.0 Safari/537.36")
    r.add_header("Accept", "application/json")
    r.add_header("Accept-Language", "en-US,en;q=0.9")
    if body is not None:
        r.data = json.dumps(body).encode()
    try:
        resp = urllib.request.urlopen(r, timeout=60)
        return resp.status, resp.read().decode("utf-8", "ignore")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "ignore")
    except Exception as e:
        return 0, repr(e)

def project_info():
    s, b = call("GET", "/v1/projects/" + REF)
    print("=== project info: %s ===" % s)
    try:
        d = json.loads(b)
        print("  name:", d.get("name"))
        print("  ref:", d.get("ref"))
        print("  region:", d.get("region"))
        print("  status:", d.get("status"))
        print("  database:", d.get("database"))
    except Exception:
        print(b[:500])

def run_sql(sql):
    s, b = call("POST", "/v1/projects/%s/database/query" % REF, {"query": sql})
    if s >= 400:
        print("SQL ERROR %s: %s" % (s, b[:500]))
        return False
    print("SQL OK: %s" % b[:500])
    return True

def run_sql_file(path):
    with open(path, encoding="utf-8") as f:
        sql = f.read()
    # Management API query 端点支持多条语句（分号分隔）
    return run_sql(sql)

if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "info"
    if mode == "info":
        project_info()
    elif mode == "exec":
        run_sql_file(sys.argv[2])
    elif mode == "query":
        run_sql(sys.argv[2])
