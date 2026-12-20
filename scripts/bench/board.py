#!/usr/bin/env python3
"""记分牌：每种格式，对手里最快的那个 对 我们各条路（同一轮里测的）。
用法：scripts/bench/board.py <结果.json>[+<补测.json>…] [网络,…] [--md]     （从仓库根目录跑；结果是 run.py / shards.sh 出的那种）
用 + 连起来的几份结果合在一起看：后面的只补前面没有的方式（比如后来单独补测的「替对手调过参数」那几组）。
首帧 / 跳转（三次平均）的结果、续播（run.py --resume）的结果都认；--md 出 Markdown 表（docs/perf.md 里的表就是它出的）。
对手 = VLC（默认 / 快速跳转 / 网络缓冲缩短）、原版 mpv（默认 / 关掉精确跳转 / 自带的低延迟配置 / 照 Hazel 的设置调）、Jellyfin（原文件 / HLS）；首帧量到了但跳转做不了的（VLC 播 HTTP 上的 TS）首帧照样算。
带 * 的格子 = 没赢过对手里最快的。"""
import json, os, subprocess, sys

here = os.path.dirname(os.path.abspath(__file__))
RIVALS = ["vlc-file", "vlc-fast-file", "vlc-c100-file", "vlc-c300-file", "mpv-file", "mpv-fast-file", "mpv-lowlat-file", "hazel-file", "jf-direct", "jf-hls"]
OURS = ["app-file", "app", "app-pre", "app-tun", "app-pre-tun"]
NAMES = {"vlc-file": "VLC", "vlc-fast-file": "VLC 快跳", "mpv-file": "mpv", "mpv-fast-file": "mpv 快跳", "jf-direct": "Jellyfin", "jf-hls": "Jellyfin HLS",
         "vlc-c100-file": "VLC 缓冲 100ms", "vlc-c300-file": "VLC 缓冲 300ms", "mpv-lowlat-file": "mpv 低延迟", "hazel-file": "mpv 照 Hazel 调",
         "app-file": "直接播原文件", "app": "配我们的服务器", "app-pre": "同左，已提前取", "app-tun": "远程直连（隧道）", "app-pre-tun": "隧道，已提前取"}
NETS = {"lan": "局域网", "wan": "外网（往返 60ms，20Mbit）", "far": "跨洋（往返 200ms，10Mbit）", "fast": "外网（往返 150ms，100Mbit）"}
avg = lambda l: sum(l) / len(l) if l else None
num = lambda v: "—" if v is None else f"{v:.2f}"


def best(cells, key):
    """对手里 key 这一项最小的 (值, 方式)"""
    c = [(cells[m][key], m) for m in RIVALS if m in cells and cells[m].get(key) is not None and (not cells[m].get("fail") or (key == "first" and cells[m].get("noseek")))]
    return min(c) if c else (None, "")


def table(head, rows, md):
    if md:
        print("| " + " | ".join(head) + " |\n|" + "|".join("---" if i == 0 else "---:" for i in range(len(head))) + "|")
        for r in rows: print("| " + " | ".join(r) + " |")
    else:
        w = [max(len(str(x)) + sum(1 for ch in str(x) if ord(ch) > 0x2e80) for x in col) + 2 for col in zip(head, *rows)]
        pad = lambda s, n: s + " " * (n - len(s) - sum(1 for ch in s if ord(ch) > 0x2e80))
        for r in [head, *rows]: print("".join(pad(str(x), n) for x, n in zip(r, w)))


def load(path):
    """一份结果 → {网络: {文件: {方式: {first, seek, resume…}}}}（每格 5 次的中位数，summarize.py 算的）"""
    out = {}
    for p in path.split("+"):
        A = json.loads(subprocess.run([sys.executable, os.path.join(here, "summarize.py"), p, "--json"], capture_output=True, text=True, check=True).stdout)
        for net, files in A.items():
            for f, modes in files.items():
                for m, cell in modes.items(): out.setdefault(net, {}).setdefault(f, {}).setdefault(m, cell)
    return out


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    md = "--md" in sys.argv
    A = load(args[0])
    for net in (args[1].split(",") if len(args) > 1 else list(A)):
        files = sorted(A[net])
        ours = [m for m in OURS if any(m in A[net][f] for f in files)]
        resume = any("resume" in c for f in files for c in A[net][f].values())
        keys = ["resume"] if resume else ["first", "seek"]
        lose = 0
        rows = []
        sums = {(m, k): [] for m in ours + ["rival"] for k in keys}
        for f in files:
            row = [f]
            bs = {k: best(A[net][f], k) for k in keys}
            row.append(" / ".join(f"{num(bs[k][0])}" for k in keys) + ("" if bs[keys[0]][0] is None else f"（{' / '.join(NAMES[bs[k][1]] if bs[k][1] else '—' for k in keys)}）"))
            for k in keys:
                if bs[k][0] is not None: sums[("rival", k)].append(bs[k][0])
            for m in ours:
                c = A[net][f].get(m, {})
                parts = []
                for k in keys:
                    v = c.get(k)
                    bad = v is not None and bs[k][0] is not None and v > bs[k][0] + 0.004
                    lose += bad
                    if v is not None: sums[(m, k)].append(v)
                    parts.append(num(v) + ("*" if bad else ""))
                row.append(" / ".join(parts))
            rows.append(row)
        rows.append(["平均", " / ".join(num(avg(sums[("rival", k)])) for k in keys), *[" / ".join(num(avg(sums[(m, k)])) for k in keys) for m in ours]])
        what = "续播：打开 → 上次看到的位置出画面" if resume else "首帧 / 跳转"
        print(f"\n{'### ' if md else '=== '}{NETS.get(net, net)} · {what}（秒）\n")
        table(["格式", "对手里最快的", *[NAMES[m] for m in ours]], rows, md)
        print(f"\n没赢的格子：{lose}")


if __name__ == "__main__":
    main()
