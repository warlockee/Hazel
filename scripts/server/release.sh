#!/bin/bash
# 发 Hazel 服务器的免 Docker 版：Linux 包（get.hazel.direct/install.sh 装的就是它）、Windows 安装程序、Mac 的 dmg。
#   scripts/server/release.sh [linux] [windows] [macos]      默认三样都发；没提到的在清单里原样留着
# 在 alien-hub 上跑（下载站就在本机 /data/hazel-web）。版本号跟着 flutter_proto/pubspec.yaml（和 App 同号）。
# 发的是已经推到 origin/main 的代码：Windows 和 Mac 那两台机器（ssh 别名 win、mbp）各自检出同一个提交，
# 出安装程序并跑一遍自检（scripts/server/build-win.ps1、build-mac.sh → selftest.mjs），自检不过就不发。
# 清单 /data/hazel-web/releases/server.json：{ files: { "linux-x64" | "linux-arm64" | "win-x64" | "macos": { url, sha256, size, version } } }
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; REL=/data/hazel-web/releases; OUT="$ROOT/release-out/server"
CACHE="${HAZEL_PKG_CACHE:-$HOME/.cache/hazel-server-build}"
V=$(sed -n 's/^version: *\([0-9.]*\)+.*/\1/p' "$ROOT/flutter_proto/pubspec.yaml")
[ $# -gt 0 ] || set -- linux windows macos
cd "$ROOT"
git fetch -q origin
SHA=$(git rev-parse HEAD)
[ "$SHA" = "$(git rev-parse origin/main)" ] || { echo "先把提交推到 origin/main：现在本地的提交和它不一样"; exit 1; }
git diff --quiet HEAD -- nas-backend net scripts/server deploy/server || { echo "nas-backend / net / scripts/server / deploy/server 里有没提交的改动"; exit 1; }
REPO=https://github.com/warlockee/Hazel.git
pub=()   # 键=文件
for what in "$@"; do
  case "$what" in
    linux)
      scripts/server/package.sh linux-x64 linux-arm64
      pub+=("linux-x64=$OUT/hazel-server-$V-linux-x64.tar.gz" "linux-arm64=$OUT/hazel-server-$V-linux-arm64.tar.gz") ;;
    windows)
      scripts/server/package.sh win-x64
      echo "== Windows 安装程序（在 win 上出，装一遍、自检、卸载）"
      GIT="& 'C:\\Program Files\\Git\\cmd\\git.exe'"
      ssh -n win "powershell -NoProfile -Command \"New-Item -ItemType Directory -Force D:\\dev\\hazel-out\\server | Out-Null\""
      scp -q "$OUT/hazel-server-$V-win-x64.zip" win:D:/dev/hazel-out/server/
      ssh -n -o ServerAliveInterval=30 win "powershell -NoProfile -ExecutionPolicy Bypass -Command \"\$ErrorActionPreference='Stop'; if (!(Test-Path D:\\dev\\hazel-build\\.git)) { $GIT clone -q $REPO D:\\dev\\hazel-build; if (\$LASTEXITCODE) { exit 1 } }; Set-Location D:\\dev\\hazel-build; $GIT fetch -q origin; if (\$LASTEXITCODE) { exit 1 }; $GIT checkout -q --force --detach $SHA; if (\$LASTEXITCODE) { exit 1 }; powershell -NoProfile -ExecutionPolicy Bypass -File scripts\\server\\build-win.ps1 -Version $V -Zip D:\\dev\\hazel-out\\server\\hazel-server-$V-win-x64.zip -Out D:\\dev\\hazel-out\\server; exit \$LASTEXITCODE\"" \
        | grep -v '^\[scan\]' | sed -E 's/([0-9]{1,3}\.){3}[0-9]{1,3}/IP/g'
      scp -q "win:D:/dev/hazel-out/server/HazelServer-$V-setup.exe" "$OUT/"
      ssh -n win "powershell -NoProfile -Command \"Remove-Item D:\\dev\\hazel-out\\server\\hazel-server-$V-win-x64.zip -Force\""
      rm -f "$OUT/hazel-server-$V-win-x64.zip"
      pub+=("win-x64=$OUT/HazelServer-$V-setup.exe") ;;
    macos)
      echo "== Mac（在 mbp 上组 App、签名、公证、自检）"
      ssh -n mbp "set -e; [ -d ~/hazel-build/.git ] || git clone -q $REPO ~/hazel-build; cd ~/hazel-build; git fetch -q origin; git checkout -q --force --detach $SHA; [ -x ~/hazel-out/server-ffmpeg/out/ffmpeg ] || scripts/server/ffmpeg-mac.sh"
      mkdir -p "$CACHE/ffmpeg-macos"
      scp -q mbp:hazel-out/server-ffmpeg/out/ffmpeg mbp:hazel-out/server-ffmpeg/out/ffprobe mbp:hazel-out/server-ffmpeg/out/VERSION.txt "$CACHE/ffmpeg-macos/"
      FFMPEG_DIR="$CACHE/ffmpeg-macos" scripts/server/package.sh macos-arm64 macos-x64
      ssh -n mbp "mkdir -p ~/hazel-out/server/$V"
      scp -q "$OUT/hazel-server-$V-macos-arm64.tar.gz" "$OUT/hazel-server-$V-macos-x64.tar.gz" "mbp:hazel-out/server/$V/"
      ssh -n -o ServerAliveInterval=30 mbp "cd ~/hazel-build && bash scripts/server/build-mac.sh $V ~/hazel-out/server/$V" | grep -v '^\[scan\]\|replacing existing signature' | sed -E 's/([0-9]{1,3}\.){3}[0-9]{1,3}/IP/g'
      scp -q "mbp:hazel-out/server/$V/HazelServer-$V.dmg" "$OUT/"
      ssh -n mbp "rm -f ~/hazel-out/server/$V/hazel-server-$V-macos-arm64.tar.gz ~/hazel-out/server/$V/hazel-server-$V-macos-x64.tar.gz"
      rm -f "$OUT/hazel-server-$V-macos-arm64.tar.gz" "$OUT/hazel-server-$V-macos-x64.tar.gz"
      pub+=("macos=$OUT/HazelServer-$V.dmg") ;;
    *) echo "不认识：$what（linux / windows / macos）"; exit 2 ;;
  esac
done
for kv in "${pub[@]}"; do [ -s "${kv#*=}" ] || { echo "没出来：${kv#*=}"; exit 1; }; done
python3 - "$REL" "$V" "${pub[@]}" <<'PY'
import hashlib, json, os, shutil, sys
rel, v, items = sys.argv[1], sys.argv[2], [a.split("=", 1) for a in sys.argv[3:]]
mf = os.path.join(rel, "server.json")
files = (json.load(open(mf)) if os.path.exists(mf) else {}).get("files", {})
for key, src in items:
    name = os.path.basename(src)
    h = hashlib.sha256()
    with open(src, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""): h.update(b)
    tmp = os.path.join(rel, ".upload-" + name)
    shutil.copyfile(src, tmp); os.chmod(tmp, 0o644); os.replace(tmp, os.path.join(rel, name))
    # 地址里带上内容的指纹：同一个版本号重发时文件名不变，CDN 和浏览器却把 /releases/ 下的东西当成永远不变的缓存着——
    # 不带的话外面拿到的还是旧包，和清单里的校验值对不上（install.sh 会拒装）
    files[key] = {"url": f"releases/{name}?h={h.hexdigest()[:12]}", "sha256": h.hexdigest(), "size": os.path.getsize(src), "version": v}
json.dump({"files": files}, open(mf + ".tmp", "w"), indent=2); os.chmod(mf + ".tmp", 0o644); os.replace(mf + ".tmp", mf)
base = lambda x: os.path.basename(x["url"].split("?")[0])
keep = {base(x) for x in files.values()}
for n in os.listdir(rel):
    if (n.startswith("hazel-server-") or n.startswith("HazelServer-")) and n not in keep: os.remove(os.path.join(rel, n)); print("清理旧包：", n)
for k, x in sorted(files.items()): print(f"  {k:12s} {x['version']}  {x['size'] // 1000000} MB  {base(x)}")
PY
# 从外面把每个包真的下一遍，和清单里的校验值对上才算发完（防的就是 CDN 给旧文件）
echo "== 核对公网下载"
python3 - "$REL/server.json" <<'PY'
import hashlib, json, sys, urllib.request
bad = 0
for k, x in sorted(json.load(open(sys.argv[1]))["files"].items()):
    h = hashlib.sha256()
    with urllib.request.urlopen(urllib.request.Request("https://get.hazel.direct/" + x["url"], headers={"User-Agent": "hazel-release-check"}), timeout=600) as r:
        for b in iter(lambda: r.read(1 << 20), b""): h.update(b)
    ok = h.hexdigest() == x["sha256"]; bad += not ok
    print(f"  {k:12s} {'一致' if ok else '不一致！公网给的不是刚发的这个文件'}")
sys.exit(1 if bad else 0)
PY
rm -f "$OUT"/hazel-server-* "$OUT"/HazelServer-*
echo "已发布：https://get.hazel.direct/server"
