#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""测试 WebDAV 连接并列出远端文件（只读，不改动）。"""
import base64
import urllib.request
import urllib.error
import urllib.parse
import sys

URL = "https://dav.jianguoyun.com/dav/"
USER = "i@thefish.icu"
PASS = "ag9mesuy7wgmr4sq"

def auth_header():
    token = base64.b64encode(("%s:%s" % (USER, PASS)).encode()).decode()
    return "Basic " + token

def propfind(path, depth="0"):
    url = URL + urllib.parse.quote(path.lstrip("/"))
    req = urllib.request.Request(url, method="PROPFIND")
    req.add_header("Authorization", auth_header())
    req.add_header("Depth", depth)
    req.add_header("Content-Type", "application/xml")
    req.data = b'<?xml version="1.0"?><propfind xmlns="DAV:"><prop><displayname/><getcontentlength/><getetag/><getlastmodified/></prop></propfind>'
    return urllib.request.urlopen(req, timeout=20)

def list_dir(path=""):
    try:
        resp = propfind(path, "1")
        body = resp.read().decode("utf-8", "ignore")
        print("STATUS", resp.status)
        # 简单提取 href
        import re
        hrefs = re.findall(r"<D:href>(.*?)</D:href>", body, re.S)
        if not hrefs:
            hrefs = re.findall(r"<d:href>(.*?)</d:href>", body, re.S)
        for h in hrefs:
            print("  href:", h)
    except urllib.error.HTTPError as e:
        print("HTTP ERROR", e.code, e.reason)
        print(e.read().decode("utf-8", "ignore")[:500])
    except Exception as e:
        print("ERROR", repr(e))

if __name__ == "__main__":
    target = sys.argv[1] if len(sys.argv) > 1 else ""
    print("=== LIST", URL + target, "===")
    list_dir(target)
