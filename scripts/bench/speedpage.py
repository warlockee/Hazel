#!/usr/bin/env python3
"""下载站「速度」页（get.hazel.direct/speed）用的数字：从测速的原始结果算出来，写成 deploy/web/site/speed-data.js。
用法：scripts/bench/speedpage.py [--check]      （从仓库根目录跑；--check 只比对，不一样就退出 1——scripts/test-speedpage.mjs 用）
页面上每一个测出来的数字都从这里来，不手写：重跑测速、换了结果文件以后再跑一遍这个脚本就是了。
哪些算对手、每格怎么取「对手里最快的」和 board.py（docs/perf.md 里的表）是同一份代码。"""
import json, os, statistics, sys

import board

here = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(here, "..", "..", "deploy", "web", "site", "speed-data.js")
DATE = "2026-12-20"
RUNS = {"first": f"results-{DATE}.json", "resume": f"results-{DATE}-resume.json", "lan": f"results-{DATE}-lan.json"}
# 测速镜像（scripts/bench/Dockerfile，Debian 13）里装的版本，2026-12-19 在镜像里查的；Jellyfin 的版本是 run.py 记在结果里的
VERSIONS = {"vlc": "3.0.24", "mpv": "0.40.0", "ffmpeg": "7.1"}
NETS = {"wan": {"rtt": 60, "mbit": 20}, "far": {"rtt": 200, "mbit": 10}}
FILES = ["h264-faststart.mp4", "h264-moov-end.mp4", "h264-mkv.mkv", "hevc.mkv", "av1.mp4", "vp9.webm", "h264-ts.ts", "mpeg4.avi", "mpeg2.mpg", "wmv2.wmv"]
r2 = lambda v: float(f"{v:.2f}")
mid = lambda l: r2(statistics.median(l))


def cells(A, net, key):
    """一个网络、一项指标：每种文件 → {rival, by, 我们的每条路}，外加「慢于对手的格子数」（不留余量，慢 1 毫秒也算）"""
    assert sorted(A[net]) == sorted(FILES), f"{net}：样片和预期的不一样 {sorted(A[net])}"
    rows, behind, raw = {}, 0, {m: [] for m in ["rival", *board.OURS]}
    for f in FILES:
        rv, by = board.best(A[net][f], key)
        assert rv is not None, f"{net} {f} {key}：对手一个都没量出来"
        row = {"rival": r2(rv), "by": by}
        raw["rival"].append(rv)
        for m in board.OURS:
            v = A[net][f][m][key]
            row[m] = r2(v)
            raw[m].append(v)
            behind += v > rv
        rows[f] = row
    gain = {m: {"min": round(min(r / v for r, v in zip(raw["rival"], raw[m])), 1), "mid": round(statistics.median(r / v for r, v in zip(raw["rival"], raw[m])), 1)} for m in board.OURS}
    return {"rows": rows, "mid": {m: mid(l) for m, l in raw.items()}, "gain": gain}, behind, len(FILES) * len(board.OURS)


def build():
    first, resume, lan = (board.load(os.path.join(here, RUNS[k])) for k in ("first", "resume", "lan"))
    out = {"date": DATE, "versions": {**VERSIONS, "jellyfin": json.load(open(os.path.join(here, RUNS["first"])))["_versions"]["jellyfin"]},
           "nets": NETS, "files": FILES, "paths": board.OURS, "runs": RUNS, "cells": {}}
    total = behind = 0
    for net in NETS:
        out["cells"][net] = {}
        for key, A in (("first", first), ("seek", first), ("resume", resume)):
            c, b, n = cells(A, net, key)
            out["cells"][net][key] = c
            behind += b; total += n
    out["score"] = {"cells": total, "behind": behind}
    # 局域网：大家都在几十毫秒，只报「多少个读数比对手里最快的慢、最多慢多少」
    lb, ln, worst = 0, 0, 0.0
    for key in ("first", "seek"):
        for f in FILES:
            rv, _ = board.best(lan["lan"][f], key)
            for m in board.OURS:
                d = lan["lan"][f][m][key] - rv
                ln += 1; lb += d > 0; worst = max(worst, d)
    out["lan"] = {"cells": ln, "behind": lb, "worstMs": round(worst * 1000)}
    # 页面正文里的 {记号} 换成的字：全在这里排好版（两位小数的秒、一位小数的倍数），页面和测试都只查这张表
    say = {"date": DATE, "cells": str(total), "behind": str(behind), "lan.cells": str(ln), "lan.behind": str(lb), "lan.worst": str(out["lan"]["worstMs"]),
           **{f"v.{k}": v for k, v in out["versions"].items()}}
    for net in NETS:
        for key in ("first", "seek", "resume"):
            for m, v in out["cells"][net][key]["mid"].items(): say[f"{net}.{key}.{m}"] = f"{v:.2f}"
    for m in board.OURS:   # 「最少的一格也是对手的几分之一」：两种网络、三项指标、十种文件里倍数最小的那一格
        say[f"least.{m}"] = f"{min(out['cells'][n][k]['gain'][m]['min'] for n in NETS for k in ('first', 'seek', 'resume')):.1f}"
    server = [m for m in board.OURS if m != "app-file"]   # 用到 Hazel 服务器的那四条路
    say["server.cells"] = str(len(server) * len(FILES) * len(NETS) * 3)
    say["least.server"] = min((say[f"least.{m}"] for m in server), key=float)
    out["say"] = say
    return "// 由 scripts/bench/speedpage.py 从 scripts/bench/results-*.json 生成，不要手改。\nexport default " + json.dumps(out, ensure_ascii=False, indent=1) + ";\n"


if __name__ == "__main__":
    text = build()
    if "--check" in sys.argv:
        same = os.path.exists(OUT) and open(OUT, encoding="utf-8").read() == text
        print("speed-data.js 和原始结果一致" if same else "speed-data.js 和原始结果对不上：重跑 scripts/bench/speedpage.py")
        sys.exit(0 if same else 1)
    open(OUT, "w", encoding="utf-8").write(text)
    d = json.loads(text.split("export default ", 1)[1].rstrip(";\n"))
    print(f"写好了 {os.path.relpath(OUT)}：外网 + 跨洋 {d['score']['cells']} 格，慢于对手 {d['score']['behind']} 格；局域网 {d['lan']['cells']} 个读数里 {d['lan']['behind']} 个慢，最多 {d['lan']['worstMs']} 毫秒")
    for net in d["nets"]:
        for k in ("first", "seek", "resume"):
            c = d["cells"][net][k]
            print(f"  {net:3} {k:6} 中位数  对手 {c['mid']['rival']:.2f}  " + "  ".join(f"{m} {c['mid'][m]:.2f}（×{c['gain'][m]['min']}～，中位 ×{c['gain'][m]['mid']}）" for m in d["paths"]))
