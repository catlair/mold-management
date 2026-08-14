#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""计算 remote.db 修复前后与远端 document 组件的 sha256。"""
import hashlib
import os

def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()

files = [
    r"C:\Users\Administrator\mold-management\tool\remote.db",
    r"C:\Users\Administrator\mold-management\tool\remote.db.before_fix.bak",
]
for f in files:
    if os.path.exists(f):
        print(os.path.basename(f), os.path.getsize(f), sha256(f))
    else:
        print(f, "NOT FOUND")

print("remote manifest document sha256: a5fd5476be7164ca44ea544e80e74741e992e05007268a971560e033f8a281b5")
