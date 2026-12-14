#!/bin/bash
# 自己编 macOS / iPhone / Windows 的播放内核 libmpv（FFmpeg 7.1.6 + mpv 0.40，和安卓那份同版本），
# 替掉 media_kit 自带的 2023 年旧版（FFmpeg 6.0 / mpv 0.36）。
#
#   scripts/libmpv/desktop/build.sh <目标> [工作目录，默认 ~/hazel-mpv-desktop]
#   目标：macos-arm64 | macos-x86_64 | ios-arm64 | iossim-arm64 | iossim-x86_64 | windows-x86_64
#
# 苹果的目标在 Mac 上编（要 Xcode）；Windows 的在 Linux 上用 mingw 交叉编（见同目录 Dockerfile 和 windows.sh）。
# 工具：meson、ninja、cmake、pkgconf、nasm、python3、git 要在 PATH 里（苹果那边见 apple.sh，它会自己备好）。
# 产物：<工作目录>/<目标>/prefix/lib/libmpv.2.dylib 或 prefix/bin/libmpv-2.dll —— 除系统库外全部静态链进这一个文件。
# 打包成 xcframework / 压缩包见 apple.sh、windows.sh。
#
# FFmpeg 开哪些解码器 / 格式和安卓一样（flavor.txt，media-kit 的 default 档），只是不加 --enable-small：
# 桌面上软解的速度比体积要紧。
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
T="${1:?目标}"; WORK="${2:-$HOME/hazel-mpv-desktop}"
SRC="$WORK/src"; P="$WORK/$T/prefix"; B="$WORK/$T/build"
J="$( (sysctl -n hw.ncpu 2>/dev/null || nproc) )"
mkdir -p "$SRC" "$P/lib/pkgconfig" "$B"

get() { [ -d "$SRC/$1" ] || git clone -q --depth 1 --branch "$2" ${4:-} "$3" "$SRC/$1"; }
get mbedtls    v3.6.5      https://github.com/Mbed-TLS/mbedtls.git "--recursive --shallow-submodules" &
get dav1d      1.5.1       https://code.videolan.org/videolan/dav1d.git &
get libxml2    v2.10.3     https://gitlab.gnome.org/GNOME/libxml2.git &
get ffmpeg     n7.1.6      https://github.com/FFmpeg/FFmpeg.git &
get freetype   VER-2-13-0  https://gitlab.freedesktop.org/freetype/freetype.git &
get fribidi    v1.0.12     https://github.com/fribidi/fribidi.git &
get harfbuzz   7.2.0       https://github.com/harfbuzz/harfbuzz.git &
get libass     0.17.3      https://github.com/libass/libass.git &
get libplacebo v7.349.0    https://code.videolan.org/videolan/libplacebo.git "--recursive --shallow-submodules" &
get mpv        v0.40.0     https://github.com/mpv-player/mpv.git &
get uchardet   v0.0.8      https://gitlab.freedesktop.org/uchardet/uchardet.git &
wait
case "$T" in windows-*)
  get zlib      v1.3.1        https://github.com/madler/zlib.git
  get win-iconv v0.0.8        https://github.com/win-iconv/win-iconv.git
  # ANGLE 只要头文件（mpv 的 d3d11 硬解接到 ANGLE 上要用）
  [ -d "$SRC/angle" ] || { git clone -q --depth 1 --branch chromium/6778 --filter=blob:none --sparse https://github.com/google/angle.git "$SRC/angle"
                           git -C "$SRC/angle" sparse-checkout set include; }
esac

# ——— 每个目标的工具链 ———
MESON_SYS=darwin; CMAKE_SYS=Darwin; FF_OS=darwin; EXTRA_C=(); FF_EXTRA=(); MPV_EXTRA=(); TRI=
case "$T" in
  macos-*|ios-*|iossim-*)
    ARCH="${T#*-}"
    case "$T" in
      macos-*)  SDKN=macosx;          MIN="-mmacosx-version-min=11.0" ;;
      ios-*)    SDKN=iphoneos;        MIN="-miphoneos-version-min=13.0"; CMAKE_SYS=iOS ;;
      iossim-*) SDKN=iphonesimulator; MIN="-mios-simulator-version-min=13.0"; CMAKE_SYS=iOS ;;
    esac
    SDK="$(xcrun --sdk $SDKN --show-sdk-path)"
    CC="$(xcrun -f clang)"; CXX="$(xcrun -f clang++)"; AR="$(xcrun -f ar)"; RANLIB="$(xcrun -f ranlib)"; STRIP="$(xcrun -f strip)"; NM="$(xcrun -f nm)"
    EXTRA_C=(-arch "$ARCH" -isysroot "$SDK" "$MIN")
    CPU_FAMILY=$([ "$ARCH" = arm64 ] && echo aarch64 || echo x86_64); FF_ARCH=$CPU_FAMILY
    FF_EXTRA=(--enable-videotoolbox --enable-audiotoolbox --disable-dxva2 --enable-iconv)
    case "$T" in
      # 硬解出来的画面要接到 OpenGL 上（videotoolbox-gl），这要 gl-cocoa → cocoa；mpv 0.40 的 cocoa 部分离不开 Swift，
      # 所以 Swift 也得开（只编它的公共部分，窗口、媒体键、触控栏这些播放器自己的界面都关掉）。
      macos-*) MPV_EXTRA=(-Dcoreaudio=enabled -Dcocoa=enabled -Dgl-cocoa=enabled -Dvideotoolbox-gl=enabled -Dswift-build=enabled
                          "-Dswift-flags=-target $ARCH-apple-macos11.0"
                          -Dmacos-cocoa-cb=disabled -Dmacos-media-player=disabled -Dmacos-touchbar=disabled -Diconv=enabled) ;;
      # avfoundation 那个音频输出在 0.40 里带了 macOS 专用的代码，iOS 上编不过；iOS 用 audiounit
      # videotoolbox-gl 是 macOS 那条硬解通路，iOS 走 ios-gl；不关掉的话两套会一起编进来、互相冲突
      *)       MPV_EXTRA=(-Daudiounit=enabled -Dios-gl=enabled -Dvideotoolbox-gl=disabled -Dcoreaudio=disabled -Davfoundation=disabled -Dcocoa=disabled
                          -Dswift-build=disabled -Diconv=enabled) ;;
    esac
    ;;
  windows-x86_64)
    TRI=x86_64-w64-mingw32; MESON_SYS=windows; CMAKE_SYS=Windows; FF_OS=mingw32; CPU_FAMILY=x86_64; FF_ARCH=x86_64
    CC="$TRI-gcc-posix"; CXX="$TRI-g++-posix"; AR="$TRI-ar"; RANLIB="$TRI-ranlib"; STRIP="$TRI-strip"; NM="$TRI-nm"
    EXTRA_C=(-I"$SRC/angle/include")
    FF_EXTRA=(--cross-prefix="$TRI-" --enable-d3d11va --enable-dxva2 --enable-w32threads --enable-iconv --extra-libs="-lws2_32 -lbcrypt")
    MPV_EXTRA=(-Dwasapi=enabled -Degl-angle=enabled -Dd3d-hwaccel=enabled -Dd3d9-hwaccel=enabled -Dgl-win32=enabled -Diconv=enabled
               -Degl-angle-lib=disabled -Degl-angle-win32=disabled -Dd3d11=disabled -Ddirect3d=disabled -Dgl-dxinterop=disabled
               -Dwin32-smtc=disabled)
    ;;
  *) echo "不认识的目标 $T" >&2; exit 2 ;;
esac
export PKG_CONFIG_LIBDIR="$P/lib/pkgconfig:$P/share/pkgconfig"; export PKG_CONFIG_PATH=
PKGCONF="$(command -v pkgconf || command -v pkg-config)"
q() { printf "'%s'," "$@" | sed 's/,$//'; }   # 拼成 meson 的列表
CF="$(q "${EXTRA_C[@]}" -I"$P/include")"; LF="$(q "${EXTRA_C[@]}" -L"$P/lib")"
WINDRES=
if [ "$MESON_SYS" = windows ]; then
  # 末尾的 -liconv：meson 只会在编译器自带的目录里找 iconv，找不到我们编的那份；直接链上它就当成“系统自带”
  LF="$(q -L"$P/lib" -static -static-libgcc -static-libstdc++ -liconv)"; WINDRES="windres = '$TRI-windres'
dlltool = '$TRI-dlltool'"
fi
cat > "$WORK/$T/cross.ini" <<INI
[host_machine]
system = '$MESON_SYS'
cpu_family = '$CPU_FAMILY'
cpu = '$CPU_FAMILY'
endian = 'little'
[binaries]
c = '$CC'
cpp = '$CXX'
objc = '$CC'
objcpp = '$CXX'
ar = '$AR'
ranlib = '$RANLIB'
strip = '$STRIP'
nm = '$NM'
pkg-config = '$PKGCONF'
$WINDRES
[built-in options]
c_args = [$CF]
cpp_args = [$CF]
objc_args = [$CF]
objcpp_args = [$CF]
c_link_args = [$LF]
cpp_link_args = [$LF]
objc_link_args = [$LF]
objcpp_link_args = [$LF]
default_library = 'static'
buildtype = 'release'
prefix = '$P'
libdir = 'lib'
[properties]
needs_exe_wrapper = true
INI

done_() { [ -f "$B/$1.done" ]; }
mark()  { touch "$B/$1.done"; echo "  ✓ $1"; }
fresh() { local d="${B:?}/${1:?}"; [ -d "$d" ] && rm -rf -- "$d"; return 0; }
fail()  { tail -40 "$B/$1.log" >&2; echo "失败：$1（日志 $B/$1.log）" >&2; exit 1; }
ms() {  # ms <名字> [meson 选项…]
  local n="$1"; shift; done_ "$n" && return 0; echo "== $n"; fresh "$n"
  { meson setup "$B/$n" "$SRC/$n" --cross-file "$WORK/$T/cross.ini" "$@" && ninja -C "$B/$n" -j"$J" install; } > "$B/$n.log" 2>&1 || fail "$n"
  mark "$n"
}
cm() {  # cm <名字> [cmake 选项…]
  local n="$1"; shift; done_ "$n" && return 0; echo "== $n"; fresh "$n"
  local a=(-DCMAKE_SYSTEM_NAME="$CMAKE_SYS" -DCMAKE_C_COMPILER="$(command -v "$CC")" -DCMAKE_CXX_COMPILER="$(command -v "$CXX")"
           -DCMAKE_AR="$(command -v "$AR")" -DCMAKE_RANLIB="$(command -v "$RANLIB")"
           -DCMAKE_C_FLAGS="${EXTRA_C[*]}" -DCMAKE_CXX_FLAGS="${EXTRA_C[*]}"
           -DCMAKE_INSTALL_PREFIX="$P" -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF
           -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_FIND_ROOT_PATH="$P" -G Ninja)
  case "$T" in
    macos-*|ios-*|iossim-*) a+=(-DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_ARCHITECTURES="$ARCH" -DCMAKE_OSX_DEPLOYMENT_TARGET= -DCMAKE_SYSTEM_PROCESSOR="$ARCH") ;;
    windows-*) a+=(-DCMAKE_SYSTEM_PROCESSOR=x86_64 -DCMAKE_RC_COMPILER="$(command -v "$TRI-windres")") ;;
  esac
  { cmake -S "$SRC/$n" -B "$B/$n" "${a[@]}" "$@" && ninja -C "$B/$n" -j"$J" install; } > "$B/$n.log" 2>&1 || fail "$n"
  mark "$n"
}

# ——— 依赖 ———
case "$T" in windows-*)
  cm zlib -DZLIB_BUILD_EXAMPLES=OFF
  # zlib 在 mingw 下静态库叫 libzlibstatic.a，还会装一个动态库：只留静态的，名字改成 libz.a
  [ -f "$P/lib/libzlibstatic.a" ] && mv -f "$P/lib/libzlibstatic.a" "$P/lib/libz.a"
  rm -f "$P"/lib/libzlib.dll.a "$P"/bin/libzlib1.dll "$P"/bin/libzlib.dll
  cm win-iconv -DBUILD_STATIC=ON -DBUILD_SHARED=OFF -DBUILD_EXECUTABLE=OFF -DBUILD_TEST=OFF
esac
cm mbedtls -DENABLE_TESTING=OFF -DENABLE_PROGRAMS=OFF -DMBEDTLS_FATAL_WARNINGS=OFF
ms dav1d -Denable_tests=false -Denable_tools=false -Denable_examples=false
cm libxml2 -DLIBXML2_WITH_PYTHON=OFF -DLIBXML2_WITH_LZMA=OFF -DLIBXML2_WITH_ZLIB=OFF -DLIBXML2_WITH_ICONV=OFF -DLIBXML2_WITH_TESTS=OFF \
  -DLIBXML2_WITH_PROGRAMS=OFF -DLIBXML2_WITH_HTTP=OFF -DLIBXML2_WITH_FTP=OFF
ms freetype -Dharfbuzz=disabled -Dbrotli=disabled -Dpng=disabled -Dbzip2=disabled -Dzlib=internal
ms fribidi -Dtests=false -Ddocs=false -Dbin=false
ms harfbuzz -Dtests=disabled -Ddocs=disabled -Dglib=disabled -Dgobject=disabled -Dcairo=disabled -Dicu=disabled -Dfreetype=enabled \
  -Dcoretext=disabled -Dgdi=disabled -Ddirectwrite=disabled -Dutilities=disabled
FONTS=(-Dfontconfig=disabled -Drequire-system-font-provider=false)
case "$T" in windows-*) FONTS+=(-Ddirectwrite=enabled -Dcoretext=disabled) ;; *) FONTS+=(-Dcoretext=enabled -Ddirectwrite=disabled) ;; esac
ms libass "${FONTS[@]}" -Dasm=disabled -Dtest=false -Dprofile=false -Dlibunibreak=disabled
cm uchardet -DBUILD_BINARY=OFF -DBUILD_STATIC=ON
ms libplacebo -Dvulkan=disabled -Ddemos=false -Dtests=false -Dopengl=enabled -Dd3d11=disabled -Dglslang=disabled -Dshaderc=disabled \
  -Dlcms=disabled -Ddovi=disabled -Dlibdovi=disabled -Dxxhash=disabled -Dunwind=disabled
# 静态链 libplacebo 要带上 C++ 运行库
if ! grep -q 'hazel-cxx' "$P/lib/pkgconfig/libplacebo.pc"; then
  case "$T" in windows-*) CXXLIB="-lstdc++" ;; *) CXXLIB="-lc++" ;; esac
  sed -i.bak "/^Libs:/ s|\$| $CXXLIB|" "$P/lib/pkgconfig/libplacebo.pc"; echo "# hazel-cxx" >> "$P/lib/pkgconfig/libplacebo.pc"
fi

# ——— FFmpeg ———
if ! done_ ffmpeg; then
  echo "== ffmpeg"
  git -C "$SRC/ffmpeg" checkout -q .
  for p in "$HERE"/patches/ffmpeg-*.patch; do [ -f "$p" ] && git -C "$SRC/ffmpeg" apply "$p"; done
  fresh ffmpeg; mkdir -p "$B/ffmpeg"; cd "$B/ffmpeg"
  FLAVOR=(); while IFS= read -r l; do case "$l" in ''|'#'*) ;; *) FLAVOR+=("$l") ;; esac; done < "$HERE/flavor.txt"
  { "$SRC/ffmpeg/configure" --prefix="$P" --target-os=$FF_OS --arch=$FF_ARCH --enable-cross-compile \
      --cc="$CC" --cxx="$CXX" --ar="$AR" --ranlib="$RANLIB" --nm="$NM" --strip="$STRIP" --pkg-config="$PKGCONF" --pkg-config-flags=--static \
      --extra-cflags="${EXTRA_C[*]} -I$P/include" --extra-ldflags="${EXTRA_C[*]} -L$P/lib" \
      --disable-gpl --disable-nonfree --enable-version3 --enable-static --disable-shared --enable-pic --disable-vulkan --disable-stripping \
      --disable-muxers --disable-decoders --disable-encoders --disable-demuxers --disable-parsers --disable-protocols --disable-devices --disable-filters \
      --disable-doc --disable-avdevice --disable-postproc --disable-programs --disable-gray --disable-swscale-alpha \
      --enable-bsfs --disable-vaapi --disable-vdpau --disable-bzlib --disable-linux-perf --disable-mediacodec --disable-jni \
      --enable-hwaccels --enable-optimizations --enable-runtime-cpudetect \
      --enable-mbedtls --enable-libdav1d --enable-libxml2 --enable-zlib \
      --enable-avutil --enable-avcodec --enable-avfilter --enable-avformat --enable-swscale --enable-swresample --enable-network \
      "${FF_EXTRA[@]}" "${FLAVOR[@]}" && make -j"$J" && make install; } > "$B/ffmpeg.log" 2>&1 || fail ffmpeg
  cd "$WORK"; mark ffmpeg
fi

# ——— mpv ———
if ! done_ mpv; then
  git -C "$SRC/mpv" checkout -q .
  for p in "$HERE"/patches/mpv-*.patch; do [ -f "$p" ] && git -C "$SRC/mpv" apply "$p"; done
fi
# 依赖全是只有静态库的，自然会静态链进来。Windows 上另加 --prefer-static（连系统运行库也静态链）；
# 苹果上不能加：系统的 iconv 只有动态库，加了 meson 就说找不到。
PREFER=(); case "$T" in windows-*) PREFER=(--prefer-static) ;; esac
ms mpv --default-library shared ${PREFER[@]+"${PREFER[@]}"} -Dgpl=false -Dlibmpv=true -Dcplayer=false -Dlua=disabled -Djavascript=disabled \
  -Dvulkan=disabled -Dmanpage-build=disabled -Dhtml-build=disabled -Dpdf-build=disabled -Dtests=false \
  -Dgl=enabled -Dplain-gl=enabled -Duchardet=enabled -Dzlib=enabled -Dlibarchive=disabled -Dlibbluray=disabled -Ddvdnav=disabled -Dcdda=disabled \
  -Dlcms2=disabled -Drubberband=disabled -Dzimg=disabled -Dlibavdevice=disabled -Dsdl2-audio=disabled -Dsdl2-video=disabled -Dsdl2-gamepad=disabled \
  -Dopenal=disabled -Djpeg=disabled -Dvapoursynth=disabled -Dcplugins=disabled "${MPV_EXTRA[@]}"
ls -la "$P"/lib/libmpv*.dylib "$P"/bin/libmpv*.dll 2>/dev/null || true
