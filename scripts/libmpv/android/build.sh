#!/bin/bash
# 自己编安卓的播放内核 libmpv.so（FFmpeg 7.1 + mpv 0.40），替掉 media_kit 自带的 2023 年旧版（FFmpeg 6.0）。
#   scripts/libmpv/android/build.sh [工作目录，默认 ~/hazel-mpv]
# 要求：Linux、docker、Android SDK 里装了 NDK 27.2.12479018（$ANDROID_HOME，默认 ~/.local/opt/android-sdk）。
# 在 5900X 上全新编四种架构约 6 分钟。产物：
#   <工作目录>/out/<架构>/libmpv.so   去掉符号的成品
# 编完把 out/ 拷到 flutter_proto/android/app/src/main/jniLibs/，并用打印出来的校验和更新
# flutter_proto/android/app/libmpv.sha256（打包时 Gradle 会核对，对不上就不让打）。
#
# 做法：沿用 media-kit 的编译脚本（固定在一个提交上），只改三处——
#   buildscripts.patch  版本换成 FFmpeg 7.1.6 / mpv 0.40.0 / mbedtls 3.6.5 / dav1d 1.5.1 / NDK 27.2，加上 mpv 0.40 必需的 libplacebo
#   mpv.patch           ① media_kit 要的 mpv_lavc_set_java_vm（把 Java 虚拟机交给 FFmpeg，硬解靠它）
#                       ② 换画面输出后先跳回关键帧再解码（原来是先喂一次解码器再跳；有的系统解码器收到非关键帧就不再吐数据，
#                          FFmpeg 会原地死等，整个播放器卡死——安卓模拟器必现）
#   mpv-quick-first-frame.patch（和桌面共用，在 ../desktop/patches/）  打开 / 跳转后第一帧解出来就上屏，不再等第二帧；
#                       跳转时不等旧画面的上屏时刻。由 video-quick-first-frame 这个开关控制，App 里打开
#   mpv-align-start.patch（同上，共用）  开始 / 继续放时画面不等声音：声音设备报的延迟（蓝牙耳机 0.2 秒上下）原来会让画面
#                       走一两帧就停那么久，现在画面照走，声音跳过已经晚了的那一段再接上。由 audio-align-start 控制，App 里打开
# FFmpeg 的编译选项（开哪些解码器 / 格式）用的是 media-kit 的 default 档，和旧内核一样。
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-$HOME/hazel-mpv}"
SDK="${ANDROID_HOME:-$HOME/.local/opt/android-sdk}"
NDK=27.2.12479018
UPSTREAM=1ecf5100ec0f75e1d0630f48851b85769c92eed2   # media-kit/libmpv-android-video-build，v1.1.11
[ -d "$SDK/ndk/$NDK" ] || { echo "没有 NDK $NDK：$SDK/ndk/$NDK" >&2; exit 1; }
mkdir -p "$WORK"; cd "$WORK"
docker build -q -t hazel-mpvbuild "$HERE" >/dev/null

if [ ! -d build ]; then
  git clone -q https://github.com/media-kit/libmpv-android-video-build build
  git -C build checkout -q "$UPSTREAM"
  git -C build apply "$HERE/buildscripts.patch"
fi
B="$WORK/build/buildscripts"
cp "$B/flavors/default.sh" "$B/scripts/ffmpeg.sh"; chmod +x "$B"/scripts/*.sh
mkdir -p "$B/sdk/bin" "$B/deps"; ln -sfn /sdk "$B/sdk/android-sdk-linux"

# 源码：版本和 buildscripts.patch 里的 depinfo.sh 一致
get() { [ -d "$B/deps/$1" ] || git clone -q --depth 1 --branch "$2" ${4:-} "$3" "$B/deps/$1"; }
get mbedtls    v3.6.5      https://github.com/Mbed-TLS/mbedtls.git "--recursive --shallow-submodules" &
get dav1d      1.5.1       https://code.videolan.org/videolan/dav1d.git &
get libxml2    v2.10.3     https://gitlab.gnome.org/GNOME/libxml2.git &
get ffmpeg     n7.1.6      https://github.com/FFmpeg/FFmpeg.git &
get freetype   VER-2-13-0  https://gitlab.freedesktop.org/freetype/freetype.git &
get fribidi    v1.0.12     https://github.com/fribidi/fribidi.git &
get harfbuzz   7.2.0       https://github.com/harfbuzz/harfbuzz.git &
get libass     0.17.1      https://github.com/libass/libass.git &
get libplacebo v7.349.0    https://code.videolan.org/videolan/libplacebo.git "--recursive --shallow-submodules" &
get mpv        v0.40.0     https://github.com/mpv-player/mpv.git &
wait
git -C "$B/deps/mpv" checkout -q . && git -C "$B/deps/mpv" apply "$HERE/mpv.patch" "$HERE/../desktop/patches/mpv-quick-first-frame.patch" "$HERE/../desktop/patches/mpv-align-start.patch"

run() { docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$WORK:$WORK" -v "$SDK:/sdk:ro" -w "$B" hazel-mpvbuild ./build.sh "$@"; }
STRIP="$SDK/ndk/$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip"
rm -rf out
for pair in arm64:arm64-v8a armv7l:armeabi-v7a x86_64:x86_64 x86:x86; do
  arch="${pair%%:*}"; abi="${pair##*:}"
  echo "== $abi"
  # 各架构共用源码目录（mbedtls 是原地编的），所以一个一个来；每次都清掉重配，不然 meson 会悄悄把 mpv 改编成静态库
  run --arch "$arch" --clean mpv > "$WORK/$arch.log" 2>&1 || { echo "失败，日志 $WORK/$arch.log" >&2; tail -20 "$WORK/$arch.log" >&2; exit 1; }
  mkdir -p "out/$abi"; "$STRIP" --strip-all -o "out/$abi/libmpv.so" "$B/prefix/$abi/lib/libmpv.so"
done
(cd out && sha256sum */libmpv.so)
