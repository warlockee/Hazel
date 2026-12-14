#!/bin/bash
# 在 Linux 上（docker）交叉编 Windows 的 libmpv-2.dll，并打成 media_kit 认的压缩包。
#   scripts/libmpv/desktop/windows.sh [工作目录，默认 ~/hazel-mpv-desktop]
# 产物：<工作目录>/out/libmpv-windows-x86_64.7z（里面是 libmpv-2.dll、libmpv.dll.a 和 include/mpv/*.h），并打印 md5 / sha256。
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; WORK="${1:-$HOME/hazel-mpv-desktop}"; mkdir -p "$WORK/out"
docker build -q -t hazel-mpvwin "$HERE" >/dev/null
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$HERE:/s:ro" -v "$WORK:$WORK" hazel-mpvwin bash -c "
  set -e; git config --global --add safe.directory '*'
  /s/build.sh windows-x86_64 '$WORK'
  P='$WORK/windows-x86_64/prefix'; S='$WORK/out/stage'; mkdir -p \$S/include; cd \$S
  x86_64-w64-mingw32-strip --strip-unneeded -o libmpv-2.dll \$P/bin/libmpv-2.dll
  cp -r \$P/include/mpv include/; cp \$P/lib/libmpv.dll.a .   # 插件链接时要这个导入库
  x86_64-w64-mingw32-objdump -p libmpv-2.dll | grep 'DLL Name' | sort -u
  rm -f ../libmpv-windows-x86_64.7z; 7z a -bso0 -mx=9 ../libmpv-windows-x86_64.7z libmpv-2.dll libmpv.dll.a include >/dev/null"
cd "$WORK/out"; ls -la libmpv-windows-x86_64.7z stage/libmpv-2.dll; md5sum libmpv-windows-x86_64.7z; sha256sum libmpv-windows-x86_64.7z
