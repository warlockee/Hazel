#!/usr/bin/env python3
"""App 里「开源许可」页要用的许可文本：flutter_proto/assets/licenses/*.txt。

Dart 包的许可 Flutter 自己会收进许可页；它看不见的是 App 里另带的两块原生的东西：
  · 播放内核 libmpv（mpv + FFmpeg，以及静态带进去的字幕、字体、TLS 等库；Windows 版另带 ANGLE）
  · 网络内核 hazelnet（Go 编的，带 quic-go 等）
这个脚本按编译脚本（scripts/libmpv/*/build.sh）和 net/go.mod 里钉住的版本，从各库源码的同一个标签里把许可文件
原样取出来，一个库写成一个文件。App 是「目录里有什么就列什么」（lib/licenses.dart），所以加库只要在下面的表里
加一行、重跑一遍；版本和编译脚本对不上时 flutter test 会报（test/licenses_test.dart）。

  scripts/licenses.py     重新取一遍（要联网、要 git；Go 的那几个取自本机的模块缓存，没有就先在 net/ 里 go mod download）
"""
import hashlib, os, re, shutil, subprocess, sys, tempfile, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
OUT = os.path.join(ROOT, "flutter_proto", "assets", "licenses")
REPO = "https://github.com/warlockee/Hazel"
SITE = "https://get.hazel.direct"   # 下载站：/open-source 页上有播放内核的源码包（scripts/libmpv/source.sh 打的）

# 播放内核里的库：编译脚本里的名字 → (显示名, 取哪几个文件, 许可, 补充说明)
PLAYER = {
    "mpv":        ("mpv", ["Copyright", "LICENSE.LGPL"], "LGPL-2.1-or-later", "Built as libmpv with -Dgpl=false."),
    "ffmpeg":     ("FFmpeg", ["LICENSE.md", "COPYING.LGPLv3", "COPYING.GPLv3"], "LGPL-3.0-or-later",
                   "Configured with --disable-gpl --disable-nonfree --enable-version3. Version 3 of the LGPL is the GNU GPL version 3 plus additional permissions, so both texts are below."),
    "libass":     ("libass", ["COPYING"], "ISC", ""),
    "freetype":   ("FreeType", ["LICENSE.TXT", "docs/FTL.TXT"], "FTL (FreeType License)",
                   "Portions of this software are copyright The FreeType Project (www.freetype.org). All rights reserved."),
    "fribidi":    ("GNU FriBidi", ["COPYING"], "LGPL-2.1-or-later", ""),
    "harfbuzz":   ("HarfBuzz", ["COPYING"], "MIT (Old MIT)", ""),
    "libplacebo": ("libplacebo", ["LICENSE"], "LGPL-2.1-or-later", ""),
    "dav1d":      ("dav1d", ["COPYING"], "BSD-2-Clause", ""),
    "libxml2":    ("libxml2", ["Copyright"], "MIT", ""),
    "mbedtls":    ("Mbed TLS", ["LICENSE"], "Apache-2.0 OR GPL-2.0-or-later", ""),
    "uchardet":   ("uchardet", ["COPYING"], "MPL-1.1 (or GPL-2.0-or-later, or LGPL-2.1-or-later)", "Desktop and iPhone / iPad builds."),
    "zlib":       ("zlib", ["LICENSE"], "Zlib", "Windows builds (other systems use the copy that comes with the system)."),
    "win-iconv":  ("win-iconv", ["readme.txt"], "Public domain", "Windows builds."),
}
# 编译脚本里不是用 get 取的：(名字, 显示名, 仓库, 标签, 文件, 许可, 说明)
EXTRA = [
    ("angle", "ANGLE", "https://github.com/google/angle", "chromium/6778", ["LICENSE"], "BSD-3-Clause",
     "Windows builds: libEGL.dll and libGLESv2.dll next to the app, and the headers libmpv is built against."),
]
# 跟着 libplacebo 一起编进去的子模块：(名字, 显示名, 父库, 子模块路径, 文件, 许可, 说明)
SUBMODULES = [
    ("fast_float", "fast_float", "libplacebo", "3rdparty/fast_float", ["LICENSE-MIT"], "MIT (or Apache-2.0, or BSL-1.0)", "Header-only; compiled into libplacebo."),
    ("glad", "glad", "libplacebo", "3rdparty/glad", ["LICENSE"], "MIT; generated loader code: CC0-1.0 / Apache-2.0", "Generates the OpenGL loader compiled into libplacebo."),
]
# 安卓版里 Gradle 拉进来的 Java / Kotlin 库（Flutter 的许可页看不见它们）：AndroidX、Kotlin 标准库、kotlinx.coroutines 都是 Apache-2.0；
# AndroidX DataStore 里另带一份 Protocol Buffers（BSD-3-Clause）。许可原文一份取自 apache.org（核对指纹），一份取自 protobuf 的仓库
APACHE = ("https://www.apache.org/licenses/LICENSE-2.0.txt", "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30")
PROTOBUF = ("https://github.com/protocolbuffers/protobuf", "v3.25.5")
# 标题用的两款字（assets/fonts，网站的 deploy/web/site/font 也是它们裁出来的）：都是 OFL 1.1，许可原文取自 Google Fonts 仓库（核对指纹）
FONTS = [
    ("font-eb-garamond", "EB Garamond", "ebgaramond", "0985066662eb755ed3683ae5482a81a9195b49ce3f7e165cc2388b3dbece7dd7"),
    ("font-noto-serif-sc", "Noto Serif SC", "notoserifsc", "5e0da210fb04058a8c0087985d2d456b931c2579811a49655721d3cf0c36b6d6"),
]
# Go 模块的显示名（没列的用模块路径的最后一段）
GO_NAMES = {"github.com/quic-go/quic-go": "quic-go", "github.com/huin/goupnp": "goupnp", "github.com/jackpal/gateway": "gateway"}
RULE = "=" * 72


def sh(*a, cwd=None):
    return subprocess.run(a, cwd=cwd, check=True, capture_output=True, text=True).stdout


def pinned():
    """编译脚本里钉住的版本：名字 → (仓库地址, [标签…])；桌面 / iPhone 的在前，安卓不一样的跟在后面。"""
    out = {}
    for script in ("desktop", "android"):
        for line in open(os.path.join(ROOT, "scripts", "libmpv", script, "build.sh"), encoding="utf-8"):
            m = re.match(r"\s*get\s+(\S+)\s+(\S+)\s+(https://\S+)", line)
            if not m: continue
            name, tag, url = m.group(1), m.group(2), re.sub(r"\.git$", "", m.group(3))
            tags = out.setdefault(name, (url, []))[1]
            if tag not in tags: tags.append(tag)
    return out


# net/go.mod 里只有服务器用到的：它们的许可在服务器安装包自己的清单里（net/licenses.sh）。test/licenses_test.dart 里有同一份
SERVER_ONLY = {"github.com/apernet/quic-go", "github.com/andybalholm/brotli", "github.com/klauspost/compress", "github.com/refraction-networking/utls"}


def gomods():
    """编进 App 网络内核的模块：[(路径, 版本)]，外加 Go 自己的版本。只有服务器用的（net/core/quic/server.go）不算。"""
    text = open(os.path.join(ROOT, "net", "go.mod"), encoding="utf-8").read()
    mods = re.findall(r"^\s+(\S+\.\S+/\S+)\s+(v\S+)", text, re.M)
    mods = [m for m in mods if m[0] not in SERVER_ONLY]
    return mods, re.search(r"^go\s+(\S+)", text, re.M).group(1)


class Repo:
    """一个标签（或一个提交）的源码，只取要看的文件。"""
    def __init__(self, tmp, url, ref):
        self.dir = tempfile.mkdtemp(dir=tmp)
        if re.fullmatch(r"[0-9a-f]{40}", ref):
            sh("git", "init", "-q", self.dir)
            sh("git", "fetch", "-q", "--depth", "1", url, ref, cwd=self.dir)
            self.rev = "FETCH_HEAD"
        else:
            sh("git", "clone", "-q", "--depth", "1", "--branch", ref, "--filter=blob:none", "--no-checkout", url, self.dir)
            self.rev = "HEAD"

    def read(self, path):
        return sh("git", "show", f"{self.rev}:{path}", cwd=self.dir)

    def submodule(self, path):
        sha = sh("git", "ls-tree", self.rev, path, cwd=self.dir).split()[2]
        mods = self.read(".gitmodules")
        url = re.search(r"path\s*=\s*" + re.escape(path) + r"\s*\n\s*url\s*=\s*(\S+)", mods).group(1)
        return re.sub(r"\.git$", "", url), sha


def clean(text):
    # 许可页按「空行分段」排版：换页符、行尾空白去掉，别的一个字不动
    return "\n".join(l.rstrip() for l in text.replace("\f", "").replace("\r\n", "\n").split("\n")).strip("\n")


def write(slug, name, head, files):
    """head：几行说明（各占一段）；files：[(文件名, 原文)]。第一行是许可页里的条目名。"""
    body = "\n\n".join([name, *[h for h in head if h], *[f"{RULE}\n{fn}\n{RULE}\n\n{clean(t)}" for fn, t in files]])
    open(os.path.join(OUT, slug + ".txt"), "w", encoding="utf-8").write(body + "\n")
    print(f"  {slug}.txt  {len(body) // 1024 + 1} KB")


def fonts():
    for slug, name, d, want in FONTS:
        url = f"https://raw.githubusercontent.com/google/fonts/main/ofl/{d}/OFL.txt"
        raw = urllib.request.urlopen(url, timeout=30).read()
        if hashlib.sha256(raw).hexdigest() != want: sys.exit(f"{url} 的内容变了：看一眼再把指纹换掉")
        write(slug, name, [f"https://fonts.google.com/specimen/{name.replace(' ', '+')}", "Used for large titles; subset and set to a fixed weight. License: SIL Open Font License 1.1."], [("OFL.txt", raw.decode("utf-8"))])


def main():
    pins, (mods, gov) = pinned(), gomods()
    missing = [n for n in pins if n not in PLAYER]
    if missing: sys.exit("编译脚本里有、这里的表里没有的库：" + ", ".join(missing))
    shutil.rmtree(OUT, ignore_errors=True); os.makedirs(OUT)
    ver = lambda n: pins[n][1][0].lstrip("vn")
    # 第一条：这个 App 自己的说明（许可页把和 App 同名的那一条排在最前面）
    write("00-hazel", "Hazel", [
        f"Hazel 用 libmpv 放视频：mpv {ver('mpv')} 加 FFmpeg {ver('ffmpeg')}，以及这一页里列出的其它库。libmpv 按 GNU 宽通用公共许可证（LGPL）发布，Hazel 把它作为单独的动态库装载。"
        f"App 里这份 libmpv 的完整源码（每个库、我们的补丁、编译脚本）可以从 {SITE}/open-source 下载，可以用它自己编一份换进去；编译脚本也在 {REPO}/tree/main/scripts/libmpv 。"
        f"远程直连用的网络内核是 Go 写的，源码在 {REPO}/tree/main/net 。",
        f"Hazel plays video with libmpv: mpv {ver('mpv')} with FFmpeg {ver('ffmpeg')} and the other libraries listed on this page. This software uses code of FFmpeg licensed under the LGPL version 3 or later; "
        f"libmpv as a whole is distributed under the GNU Lesser General Public License, and Hazel loads it as a separate shared library. The complete source code of the copy in this app "
        f"(every library, our patches and the build scripts) can be downloaded from {SITE}/open-source - you can use it to build your own and put it in place of ours. "
        f"The build scripts are also at {REPO}/tree/main/scripts/libmpv . Remote access uses a network core written in Go; its source is at {REPO}/tree/main/net .",
    ], [])
    with tempfile.TemporaryDirectory() as tmp:
        repos = {}
        for name, (url, tags) in pins.items():
            show, files, lic, note = PLAYER[name]
            repos[name] = r = Repo(tmp, url, tags[0])
            also = f" ({', '.join(t.lstrip('vn') for t in tags[1:])} on Android)" if tags[1:] else ""
            write(name, show, [f"Version {tags[0].lstrip('vn')}{also} - {url} (tag {', '.join(tags)})", f"Part of Hazel's player core (libmpv). License: {lic}.", note],
                  [(f, r.read(f)) for f in files])
        for name, show, url, tag, files, lic, note in EXTRA:
            r = Repo(tmp, url, tag)
            write(name, show, [f"{url} (tag {tag})", f"License: {lic}.", note], [(f, r.read(f)) for f in files])
        for name, show, parent, path, files, lic, note in SUBMODULES:
            url, sha = repos[parent].submodule(path)
            r = Repo(tmp, url, sha)
            write(name, show, [f"{url} (commit {sha[:12]}, as pinned by {parent} {pins[parent][1][0]})", f"Part of Hazel's player core (libmpv). License: {lic}.", note],
                  [(f, r.read(f)) for f in files])
        apache = urllib.request.urlopen(APACHE[0], timeout=30).read()
        if hashlib.sha256(apache).hexdigest() != APACHE[1]: sys.exit(f"{APACHE[0]} 的内容变了：看一眼再把指纹换掉")
        write("android-libs", "Android libraries (AndroidX, Kotlin)", [
            "Android builds. Libraries the Android build brings in: AndroidX (Jetpack) - Copyright The Android Open Source Project; the Kotlin standard library and kotlinx.coroutines - "
            "Copyright JetBrains s.r.o. and Kotlin Programming Language contributors. License: Apache-2.0.",
            "AndroidX DataStore includes Protocol Buffers - Copyright 2008 Google Inc. License: BSD-3-Clause.",
        ], [("Apache License 2.0", apache.decode("utf-8")), ("Protocol Buffers: LICENSE", Repo(tmp, *PROTOBUF).read("LICENSE"))])
    cache = os.environ.get("GOMODCACHE") or os.path.join(os.environ.get("GOPATH") or os.path.expanduser("~/go"), "pkg", "mod")
    for mod, v in mods:
        d = os.path.join(cache, re.sub(r"[A-Z]", lambda m: "!" + m.group(0).lower(), mod) + "@" + v)
        f = next((x for x in ("LICENSE", "LICENSE.md", "LICENSE.txt", "COPYING") if os.path.exists(os.path.join(d, x))), None)
        if not f: sys.exit(f"模块缓存里没有 {mod}@{v} 的许可文件（先在 net/ 里跑 go mod download）：{d}")
        show = GO_NAMES.get(mod, mod.replace("golang.org/x/", "Go x/"))
        write("go-" + mod.split("/")[-1], show, [f"{mod}@{v}", "Part of Hazel's network core (hazelnet)."], [(f, open(os.path.join(d, f), encoding="utf-8").read())])
    goroot = os.environ.get("GOROOT") or os.path.expanduser("~/.local/opt/go")
    write("go", "Go", [f"The Go runtime and standard library (go {gov} in net/go.mod) - https://go.dev", "Part of Hazel's network core (hazelnet). License: BSD-3-Clause."],
          [("LICENSE", open(os.path.join(goroot, "LICENSE"), encoding="utf-8").read())])
    fonts()


main()
