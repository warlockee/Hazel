#!/usr/bin/env python3
"""把 run.py 的 results.json 汇总成中位数表。用法：summarize.py <results.json> [--json]"""
import json, statistics, sys
d = json.load(open(sys.argv[1]))
MODES = ["vlc-file", "vlc-fast-file", "vlc-c0-file", "vlc-c100-file", "vlc-c300-file", "mpv-file", "mpv-fast-file", "mpv-lowlat-file", "hazel-file", "app-file", "app-file-ff6", "hazel-file-precise", "jf-direct", "jf-hls", "old-first", "new-first", "new-ready", "new-ready-precise", "app", "app-pre", "tun-file", "app-tun", "app-pre-tun"]
out = {}
for key, runs in d.items():
    if key.startswith("_"): continue   # _tunnel、_versions：附带的记录，不是测量格子
    net, f, mode = key.split("|")
    res = [r for r in runs if "resume" in r and not r.get("error")]
    if any("resume" in r for r in runs):
        # 续播那种测法（run.py --resume）：每次只有一个数
        cell = {"n": len(res), "fail": len(runs) - len(res), "errors": sorted({r.get("error", "") for r in runs if r not in res})}
        if res: cell["resume"] = statistics.median(r["resume"] for r in res)
        out.setdefault(net, {}).setdefault(f, {})[mode] = cell
        continue
    ok = [r for r in runs if "first" in r and not r.get("error") and len(r.get("seeks", [])) == 3]
    cell = {"n": len(ok), "fail": len(runs) - len(ok), "errors": sorted({r.get("error", "跳转没量全") for r in runs if r not in ok})}
    part = [r for r in runs if "first" in r and r.get("error") == "NOSEEK"]
    if part and not ok: cell["first"] = statistics.median(r["first"] for r in part); cell["noseek"] = True
    if ok:
        cell["first"] = statistics.median(r["first"] for r in ok)
        cell["seeks"] = [statistics.median(r["seeks"][i] for r in ok) for i in range(3)]
        cell["seek"] = statistics.mean(cell["seeks"])
        cell["first_range"] = [min(r["first"] for r in ok), max(r["first"] for r in ok)]
        cell["kind"] = ok[0].get("kind", "file")
    out.setdefault(net, {}).setdefault(f, {})[mode] = cell
if "--json" in sys.argv: print(json.dumps(out, ensure_ascii=False, indent=1)); sys.exit()
fmt = lambda c, k: "  —  " if not c else ("失败 " if k not in c else f"{c[k]:5.2f}")
for net in out:
    for title, k in (("首帧（秒）", "first"), ("跳转，三次平均（秒）", "seek"), ("续播：打开 → 上次看到的位置（秒）", "resume")):
        if not any(k in c for f in out[net] for c in out[net][f].values()): continue
        print(f"\n== {net} · {title} ==\n" + "格式".ljust(20) + "".join(m[:13].rjust(14) for m in MODES if any(m in out[net][f] for f in out[net])))
        for f in sorted(out[net]):
            print(f.ljust(22) + "".join(fmt(out[net][f].get(m), k).rjust(14) for m in MODES if any(m in out[net][g] for g in out[net])))
