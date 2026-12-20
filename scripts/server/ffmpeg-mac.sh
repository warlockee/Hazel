#!/bin/bash
# 在 Mac 上编 Hazel 服务器（macOS 版）要带的 ffmpeg / ffprobe：FFmpeg 7.1.6 + libx264 + dav1d，
# arm64 和 x86_64 各编一份再合成通用二进制；除系统自带的库以外全部静态链进去，拷到别的 Mac 上就能跑。
#   scripts/server/ffmpeg-mac.sh [工作目录，默认 ~/hazel-out/server-ffmpeg]
# 产物：<工作目录>/out/ffmpeg、out/ffprobe（通用二进制，最低 macOS 11）、out/VERSION.txt（各部分的版本）
# 工具（meson / ninja / pkgconf / nasm）用 $HAZEL_TOOLS（默认 ~/hazel-out/tools）里那套，没有就装进去；不碰系统和 Homebrew。
# 两种架构从零编约 6 分钟（M1 Max）。编过的部分会跳过；要重编就删掉 <工作目录>/<架构>。
#
# 服务器用到的功能：libx264 / aac 编码、hls / mp4 封装、scale、mjpeg（封面）、各种解码器（AV1 软解要 dav1d）。
# 带了 libx264，所以这份 ffmpeg 是 GPL 的（和 Linux / Windows 包里那份一样）。
set -euo pipefail
WORK="${1:-$HOME/hazel-out/server-ffmpeg}"; TOOLS="${HAZEL_TOOLS:-$HOME/hazel-out/tools}"
mkdir -p "$WORK" "$TOOLS"
# ffmpeg 会把 configure 的参数（带着路径）编进程序里，-version 能看到：从一个中性的路径编，不把这台机器的用户名带进发出去的包
ln -sfn "$(cd "$WORK" && pwd)" /tmp/hazel-server-ffmpeg; WORK=/tmp/hazel-server-ffmpeg
SRC="$WORK/src"; OUT="$WORK/out"; mkdir -p "$SRC" "$OUT"
J="$(sysctl -n hw.ncpu)"

if [ ! -x "$TOOLS/venv/bin/meson" ]; then
  python3 -m venv "$TOOLS/venv"
  "$TOOLS/venv/bin/pip" install -q 'meson==1.6.1' ninja 'cmake<4' pkgconf jinja2 markupsafe
fi
if [ ! -x "$TOOLS/nasm/bin/nasm" ]; then
  N=nasm-2.16.03; D="$TOOLS/nasm-src"; mkdir -p "$D"
  curl -fsSL "https://www.nasm.us/pub/nasm/releasebuilds/2.16.03/$N.tar.xz" -o "$D/$N.tar.xz"
  echo "1412a1c760bbd05db026b6c0d1657affd6631cd0a63cddb6f73cc6d4aa616148  $D/$N.tar.xz" | shasum -a 256 -c - >/dev/null
  tar -xf "$D/$N.tar.xz" -C "$D"
  (cd "$D/$N" && ./configure --prefix="$TOOLS/nasm" >/dev/null && make -j8 >/dev/null 2>&1 && make install >/dev/null 2>&1)
fi
export PATH="$TOOLS/venv/bin:$TOOLS/nasm/bin:$PATH"
PKGCONF="$(command -v pkgconf || command -v pkg-config)"

# 源码：FFmpeg 和 dav1d 跟播放内核同版本；x264 没有发行版标签，钉在 stable 分支的一个提交上
X264_REV=b35605ace3ddf7c1a5d67a2eb553f034aef41d55
[ -d "$SRC/ffmpeg" ] || git clone -q --depth 1 --branch n7.1.6 https://github.com/FFmpeg/FFmpeg.git "$SRC/ffmpeg"
[ -d "$SRC/dav1d" ]  || git clone -q --depth 1 --branch 1.5.1 https://code.videolan.org/videolan/dav1d.git "$SRC/dav1d"
if [ ! -d "$SRC/x264" ]; then
  git clone -q --branch stable https://code.videolan.org/videolan/x264.git "$SRC/x264"
  git -C "$SRC/x264" checkout -q "$X264_REV" 2>/dev/null || echo "（注意：x264 没有 $X264_REV 这个提交，用的是 stable 分支最新的 $(git -C "$SRC/x264" rev-parse --short HEAD)；把脚本里的 X264_REV 改成它）"
fi

SDK="$(xcrun --sdk macosx --show-sdk-path)"; CC="$(xcrun -f clang)"
build() {  # build <arm64|x86_64>
  local ARCH=$1 P="$WORK/$1/prefix" B="$WORK/$1/build" FAM HOST
  [ "$ARCH" = arm64 ] && { FAM=aarch64; HOST=aarch64-apple-darwin; } || { FAM=x86_64; HOST=x86_64-apple-darwin; }
  local FLAGS="-arch $ARCH -isysroot $SDK -mmacosx-version-min=11.0"
  mkdir -p "$P/lib/pkgconfig" "$B"
  export PKG_CONFIG_LIBDIR="$P/lib/pkgconfig"; export PKG_CONFIG_PATH=
  fail() { echo "失败：$1 ${ARCH}，日志末尾：" >&2; tail -25 "$B/$1.log" >&2; exit 1; }

  if [ ! -f "$P/lib/libx264.a" ]; then
    echo "== x264 $ARCH"
    rm -rf "$B/x264"; mkdir -p "$B/x264"
    # 不设 AS：arm64 用 clang 自己汇编，x86_64 用 PATH 里的 nasm（configure 的默认）
    local XAS=(--extra-asflags=); [ "$ARCH" = arm64 ] && XAS=("--extra-asflags=$FLAGS")
    ( cd "$B/x264" && CC="$CC" "$SRC/x264/configure" --prefix="$P" --host="$HOST" --enable-static --disable-cli --disable-opencl --enable-pic \
        --extra-cflags="$FLAGS" --extra-ldflags="$FLAGS" "${XAS[@]}" \
      && make -j"$J" && make install ) > "$B/x264.log" 2>&1 || fail x264
  fi
  if [ ! -f "$P/lib/libdav1d.a" ]; then
    echo "== dav1d $ARCH"
    cat > "$B/cross.ini" <<INI
[host_machine]
system = 'darwin'
cpu_family = '$FAM'
cpu = '$FAM'
endian = 'little'
[binaries]
c = '$CC'
ar = '$(xcrun -f ar)'
ranlib = '$(xcrun -f ranlib)'
strip = '$(xcrun -f strip)'
nm = '$(xcrun -f nm)'
pkg-config = '$PKGCONF'
[built-in options]
c_args = ['-arch', '$ARCH', '-isysroot', '$SDK', '-mmacosx-version-min=11.0']
c_link_args = ['-arch', '$ARCH', '-isysroot', '$SDK', '-mmacosx-version-min=11.0']
default_library = 'static'
buildtype = 'release'
prefix = '$P'
libdir = 'lib'
INI
    rm -rf "$B/dav1d"
    { meson setup "$B/dav1d" "$SRC/dav1d" --cross-file "$B/cross.ini" -Denable_tests=false -Denable_tools=false -Denable_examples=false \
      && ninja -C "$B/dav1d" -j"$J" install; } > "$B/dav1d.log" 2>&1 || fail dav1d
  fi
  if [ ! -x "$P/bin/ffmpeg" ]; then
    echo "== ffmpeg $ARCH"
    rm -rf "$B/ffmpeg"; mkdir -p "$B/ffmpeg"
    # --disable-autodetect：不让它顺手链上机器里碰巧装着的库（Homebrew 的 SDL、xcb……），要什么明说
    ( cd "$B/ffmpeg" && "$SRC/ffmpeg/configure" --prefix="$P" --target-os=darwin --arch="$FAM" --enable-cross-compile --cc="$CC" \
        --extra-cflags="$FLAGS -I$P/include" --extra-ldflags="$FLAGS -L$P/lib" --pkg-config="$(basename "$PKGCONF")" --pkg-config-flags=--static \
        --disable-autodetect --enable-zlib --enable-videotoolbox --enable-audiotoolbox \
        --enable-gpl --enable-libx264 --enable-libdav1d \
        --enable-static --disable-shared --enable-pic --disable-doc --disable-debug --disable-ffplay \
        --enable-optimizations --enable-runtime-cpudetect \
      && make -j"$J" && make install ) > "$B/ffmpeg.log" 2>&1 || fail ffmpeg
  fi
}
build arm64
build x86_64

for b in ffmpeg ffprobe; do
  lipo -create "$WORK/arm64/prefix/bin/$b" "$WORK/x86_64/prefix/bin/$b" -output "$OUT/$b"
  strip -x "$OUT/$b"; codesign --force --sign - "$OUT/$b" 2>/dev/null
done
{ echo "FFmpeg n7.1.6（GPL：--enable-gpl --enable-libx264 --enable-libdav1d）"
  echo "x264 $(git -C "$SRC/x264" rev-parse --short HEAD)（stable 分支）"
  echo "dav1d 1.5.1"; } > "$OUT/VERSION.txt"
# 自检：两种架构都在、只依赖系统库、要用的编码器和封装都在
lipo -archs "$OUT/ffmpeg" | grep -q "x86_64" && lipo -archs "$OUT/ffmpeg" | grep -q "arm64" || { echo "失败：不是通用二进制"; exit 1; }
BAD=$(otool -L "$OUT/ffmpeg" "$OUT/ffprobe" | grep -v ":$" | grep -v "^\s*/usr/lib/\|^\s*/System/Library/" || true)
[ -z "$BAD" ] || { echo "失败：依赖了系统以外的库：$BAD"; exit 1; }
# 先整个读进来再找：grep -q 找到就退出，前面的 ffmpeg 会被 SIGPIPE 打断，pipefail 下整条算失败
CODECS="$("$OUT/ffmpeg" -hide_banner -encoders 2>/dev/null; "$OUT/ffmpeg" -hide_banner -decoders 2>/dev/null)"
case "$CODECS" in *" libx264 "*) ;; *) echo "失败：没有 libx264"; exit 1 ;; esac
case "$CODECS" in *" libdav1d "*) ;; *) echo "失败：没有 dav1d"; exit 1 ;; esac
"$OUT/ffmpeg" -v error -y -f lavfi -i testsrc=d=2:s=640x360:r=24 -f lavfi -i sine=d=2 -c:v libx264 -c:a aac -f hls -hls_time 1 "$OUT/selftest.m3u8" && rm -f "$OUT"/selftest*
echo "FFMPEG_OK $(ls -l "$OUT/ffmpeg" | awk '{print int($5/1048576)" MB"}') $(lipo -archs "$OUT/ffmpeg")"
