#!/usr/bin/env python3
"""标题用的两份字体子集：收集各页标题里出现的字，从 OFL 字体里只留这些。改了标题文案就重跑。
用法：deploy/web/fonts.py [<NotoSerifSC[wght].ttf> <EBGaramond[wght].ttf>]   （需要 fonttools、brotli；不给就从 App 里那两份裁）"""
import html, os, re, shutil, subprocess, sys, tempfile
HERE = os.path.dirname(os.path.abspath(__file__)); SITE = os.path.join(HERE, "site"); OUT = os.path.join(SITE, "font")
os.makedirs(OUT, exist_ok=True)
han = set("，。、：；？！「」《》（）·　0123456789")
for f in ("home", "index", "speed", "server", "join", "open-source", "ios-registered"):
    s = open(f"{SITE}/{f}.html", encoding="utf-8").read()
    for tag in re.findall(r"<(?:h1|h2|h3)\b.*?</(?:h1|h2|h3)>", s, re.S): han |= set(html.unescape(tag))
    for t in re.findall(r'class="frameWall.*?</a>', s, re.S): han |= set(html.unescape(re.sub(r"<[^>]*>", "", t[t.index(">") + 1:])))
    for t in re.findall(r'class="cases".*?</section>|class="(?:tagline|readout)".*?</(?:p|section)>', s, re.S): han |= set(html.unescape(t))
# 分享页、网页片库的标题写在脚本里：H("中文", "English")；服务端设置页一样
ROOT = os.path.join(HERE, "../..")
for p in (f"{SITE}/share.js", f"{SITE}/library.js", f"{SITE}/share-together.js", f"{SITE}/share-app.js", f"{ROOT}/nas-backend/setup-page.mjs"):
    for t in re.findall(r'\bH\("([^"]*)"', open(p, encoding="utf-8").read()): han |= set(t)
han = {c for c in han if ord(c) > 0x2FFF or c == "·"}
A = os.path.join(ROOT, "flutter_proto/assets/fonts"); src_han, src_latin = sys.argv[1:3] if len(sys.argv) > 2 else (f"{A}/HazelSerifSC.ttf", f"{A}/HazelSerif.ttf")
def make(src, chars, wght, out):
    with tempfile.TemporaryDirectory() as d:
        if "wght" in os.path.basename(src): subprocess.run([sys.executable, "-m", "fontTools.varLib.instancer", src, f"wght={wght}", "-o", f"{d}/a.ttf"], check=True, capture_output=True)
        else: shutil.copy(src, f"{d}/a.ttf")   # App 里那份已经定好了字重
        open(f"{d}/t", "w", encoding="utf-8").write("".join(sorted(chars)))
        subprocess.run([sys.executable, "-m", "fontTools.subset", f"{d}/a.ttf", f"--text-file={d}/t", "--flavor=woff2", "--layout-features=kern,liga,lnum,locl,palt", f"--output-file={OUT}/{out}"], check=True)
    print(out, len(chars), "字", os.path.getsize(f"{OUT}/{out}") // 1024, "KB")
make(src_han, han, 500, "hazel-han.woff2")
make(src_latin, {chr(c) for c in [*range(0x20, 0x7F), *range(0xA0, 0x100), 0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2026]}, 450, "hazel-latin.woff2")
# 服务器自己的 /setup 页随服务器带一份（只有那几个标题的字）
OUT = os.path.join(ROOT, "nas-backend/page"); shutil.copy(f"{SITE}/font/hazel-latin.woff2", f"{OUT}/latin.woff2")
make(src_han, {c for t in re.findall(r'\bH\("([^"]*)"', open(f"{ROOT}/nas-backend/setup-page.mjs", encoding="utf-8").read()) for c in t}, 500, "han.woff2")
