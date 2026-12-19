#!/bin/bash
# 把 Hazel 服务器打成不依赖 Docker 的包：自带 Node、ffmpeg / ffprobe、远程直连组件（hazel-net）。
#   scripts/server/package.sh [目标…]      目标：linux-x64 linux-arm64 win-x64 macos-arm64 macos-x64（默认前三个）
# 产物：release-out/server/hazel-server-<版本>-<目标>.tar.gz（Windows 是 .zip），解开是一个 hazel-server/ 目录：
#   node[.exe]  ffmpeg[.exe]  ffprobe[.exe]  hazel-net[.exe]  app/*.mjs  VERSION  LICENSES.txt
# Linux 的一键安装脚本（deploy/web/site/install.sh）、Windows 安装程序、Mac 的 App 都从这个目录来。
# Node 取 nodejs.org 的官方包（核对 SHASUMS256）；ffmpeg 取 BtbN/FFmpeg-Builds 的静态 GPL 版（要 libx264）。
# macOS 没有现成可信的静态 ffmpeg：用 FFMPEG_DIR=<放着 ffmpeg 和 ffprobe 的目录> 指给它（在 Mac 上自己编）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
V=$(sed -n 's/^version: *\([0-9.]*\)+.*/\1/p' "$ROOT/flutter_proto/pubspec.yaml")
NODE_V="${NODE_V:-v22.24.0}"; FF_TAG="${FF_TAG:-n8.1-latest}"; FF_V="${FF_V:-8.1}"
CACHE="${HAZEL_PKG_CACHE:-$HOME/.cache/hazel-server-build}"; OUT="$ROOT/release-out/server"
mkdir -p "$CACHE" "$OUT"
[ $# -gt 0 ] || set -- linux-x64 linux-arm64 win-x64

get() { [ -s "$CACHE/$2" ] || { echo "  下载 $2"; curl -fL --retry 3 -o "$CACHE/$2.part" "$1" && mv "$CACHE/$2.part" "$CACHE/$2"; }; }
get "https://nodejs.org/dist/$NODE_V/SHASUMS256.txt" "node-$NODE_V-SHASUMS256.txt"

for T in "$@"; do
  echo "== $T"
  os=${T%-*}; arch=${T#*-}
  W=$(mktemp -d); D="$W/hazel-server"; mkdir -p "$D/app"
  exe=""; [ "$os" = win ] && exe=".exe"
  # Node
  case "$os" in linux) n="node-$NODE_V-linux-$arch.tar.xz";; win) n="node-$NODE_V-win-$arch.zip";; macos) n="node-$NODE_V-darwin-$arch.tar.xz";; esac
  get "https://nodejs.org/dist/$NODE_V/$n" "$n"
  want=$(awk -v f="$n" '$2==f{print $1}' "$CACHE/node-$NODE_V-SHASUMS256.txt")
  [ -n "$want" ] && [ "$(sha256sum "$CACHE/$n" | cut -d' ' -f1)" = "$want" ] || { echo "Node 包校验不对：$n"; exit 1; }
  if [ "$os" = win ]; then unzip -q -j "$CACHE/$n" "${n%.zip}/node.exe" "${n%.zip}/LICENSE" -d "$W/n"; else mkdir "$W/n" && tar -xJf "$CACHE/$n" -C "$W/n" --strip-components=1 "${n%.tar.xz}/bin/node" "${n%.tar.xz}/LICENSE" && mv "$W/n/bin/node" "$W/n/node"; fi
  mv "$W/n/node$exe" "$D/"; cp "$W/n/LICENSE" "$W/node-license.txt"
  # ffmpeg / ffprobe
  if [ "$os" = macos ]; then
    : "${FFMPEG_DIR:?macOS 要用 FFMPEG_DIR 指定放 ffmpeg / ffprobe 的目录}"
    cp "$FFMPEG_DIR/ffmpeg" "$FFMPEG_DIR/ffprobe" "$D/"
  else
    case "$T" in linux-x64) f="ffmpeg-$FF_TAG-linux64-gpl-$FF_V.tar.xz";; linux-arm64) f="ffmpeg-$FF_TAG-linuxarm64-gpl-$FF_V.tar.xz";; win-x64) f="ffmpeg-$FF_TAG-win64-gpl-$FF_V.zip";; esac
    get "https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/$f" "$f"
    mkdir "$W/f"
    if [ "$os" = win ]; then unzip -q -j "$CACHE/$f" '*/bin/ffmpeg.exe' '*/bin/ffprobe.exe' -d "$W/f"; else tar -xJf "$CACHE/$f" -C "$W/f" --strip-components=2 --wildcards '*/bin/ffmpeg' '*/bin/ffprobe'; fi
    mv "$W/f/ffmpeg$exe" "$W/f/ffprobe$exe" "$D/"
  fi
  # hazel-net（纯 Go，哪个平台都能在这里交叉编出来）
  goos=$os; [ "$os" = win ] && goos=windows; [ "$os" = macos ] && goos=darwin; goarch=$arch; [ "$arch" = x64 ] && goarch=amd64
  docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -e CGO_ENABLED=0 -e GOOS=$goos -e GOARCH=$goarch -e GOFLAGS=-buildvcs=false \
    -v "$ROOT/net:/src:ro" -v "$CACHE/go:/tmp/go" -e GOPATH=/tmp/go -e GOCACHE=/tmp/go/cache -v "$D:/out" -w /src golang:1.27-alpine \
    go build -trimpath -ldflags="-s -w" -o "/out/hazel-net$exe" ./cmd/hazel-net
  # 服务端本身（和 Dockerfile 里拷的是同一批文件）
  ( cd "$ROOT/nas-backend" && cp server.mjs faststart.mjs vmkv.mjs qr.mjs subtitles.mjs codes.mjs codes-lib.mjs i18n.mjs net.mjs translate-llm.mjs translate.py "$D/app/" )
  mv "$D/hazel-net$exe" "$D/app/"
  echo "$V" > "$D/VERSION"
  { echo "Hazel server $V — https://github.com/warlockee/Hazel"; echo
    echo "This package bundles:"
    echo " - Node.js $NODE_V (https://nodejs.org) — license below"
    echo " - FFmpeg (ffmpeg, ffprobe), a GPL build — https://ffmpeg.org, source: https://github.com/FFmpeg/FFmpeg ; build scripts: https://github.com/BtbN/FFmpeg-Builds"
    echo "   FFmpeg is licensed under the GNU General Public License version 3 or later: https://www.gnu.org/licenses/gpl-3.0.html"
    echo "   It is a separate program that Hazel server runs as a child process."
    echo; echo "──────── Node.js license ────────"; cat "$W/node-license.txt"; } > "$D/LICENSES.txt"
  [ "$os" = win ] || chmod 755 "$D/node" "$D/ffmpeg" "$D/ffprobe" "$D/app/hazel-net"
  if [ "$os" = win ]; then a="$OUT/hazel-server-$V-$T.zip"; rm -f "$a"; (cd "$W" && python3 -c "import shutil,sys;shutil.make_archive(sys.argv[1][:-4],'zip','.','hazel-server')" "$a")
  else a="$OUT/hazel-server-$V-$T.tar.gz"; tar -czf "$a" -C "$W" hazel-server; fi
  rm -rf "$W"
  echo "  $(basename "$a")  $(( $(stat -c %s "$a") / 1000000 )) MB  sha256 $(sha256sum "$a" | cut -c1-16)…"
done
