#!/bin/bash
# 在 Mac 上编 macOS 和 iPhone 的 libmpv，打成 media_kit 认的 xcframework 压缩包。
#   scripts/libmpv/desktop/apple.sh [工作目录，默认 ~/hazel-out/mpv]
# 产物（<工作目录>/out/）：
#   libmpv-macos.tar.gz   xcframeworks/Mpv.xcframework（arm64 + x86_64）
#   libmpv-ios.tar.gz     xcframeworks/Mpv.xcframework（真机 arm64 + 模拟器 arm64 / x86_64）
# 和上游不同：FFmpeg、libass 等全部静态链进 Mpv 这一个库，不再是十几个 framework。
#
# 要求：Xcode、python3、git。meson / ninja / cmake / pkgconf / nasm 没有的话装到 $HAZEL_TOOLS（默认 ~/hazel-out/tools）里，
# 不碰系统和 Homebrew。五个目标从零编约 20 分钟（M1 Max）。
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-$HOME/hazel-out/mpv}"; TOOLS="${HAZEL_TOOLS:-$HOME/hazel-out/tools}"
mkdir -p "$WORK" "$TOOLS"

# ——— 工具 ———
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

for t in macos-arm64 macos-x86_64 ios-arm64 iossim-arm64 iossim-x86_64; do
  echo "#### $t"; "$HERE/build.sh" "$t" "$WORK"
done

# ——— 打包 ———
OUT="$WORK/out"; mkdir -p "$OUT"
STAGE="$(mktemp -d "$OUT/stage.XXXXXX")"
plist() {  # plist <文件> <最低系统版本键> <版本> <平台>
  cat > "$1" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleExecutable</key><string>Mpv</string>
<key>CFBundleIdentifier</key><string>io.mpv.Mpv</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleName</key><string>Mpv</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>0.40.0</string>
<key>CFBundleVersion</key><string>0.40.0</string>
<key>$2</key><string>$3</string>
<key>CFBundleSupportedPlatforms</key><array><string>$4</string></array>
</dict></plist>
XML
}
# macOS：两种架构合成一个，带版本目录的 framework
F="$STAGE/macos/Mpv.framework"; mkdir -p "$F/Versions/A/Resources"
lipo -create "$WORK/macos-arm64/prefix/lib/libmpv.2.dylib" "$WORK/macos-x86_64/prefix/lib/libmpv.2.dylib" -output "$F/Versions/A/Mpv"
strip -x "$F/Versions/A/Mpv"
install_name_tool -id "@rpath/Mpv.framework/Versions/A/Mpv" "$F/Versions/A/Mpv"
plist "$F/Versions/A/Resources/Info.plist" LSMinimumSystemVersion 11.0 MacOSX
ln -s A "$F/Versions/Current"; ln -s Versions/Current/Mpv "$F/Mpv"; ln -s Versions/Current/Resources "$F/Resources"
# iPhone：真机和模拟器各一个平铺的 framework
for t in ios-arm64:iPhoneOS iossim-arm64:iPhoneSimulator; do
  F="$STAGE/${t%%:*}/Mpv.framework"; mkdir -p "$F"
  if [ "${t%%:*}" = iossim-arm64 ]; then   # 模拟器要两种架构（Xcode 的模拟器构建默认两种都编）
    lipo -create "$WORK/iossim-arm64/prefix/lib/libmpv.2.dylib" "$WORK/iossim-x86_64/prefix/lib/libmpv.2.dylib" -output "$F/Mpv"
  else
    cp "$WORK/${t%%:*}/prefix/lib/libmpv.2.dylib" "$F/Mpv"
  fi
  strip -x "$F/Mpv"
  install_name_tool -id "@rpath/Mpv.framework/Mpv" "$F/Mpv"
  plist "$F/Info.plist" MinimumOSVersion 13.0 "${t##*:}"
done
mkdir -p "$STAGE/pk-macos/xcframeworks" "$STAGE/pk-ios/xcframeworks"
xcodebuild -create-xcframework -framework "$STAGE/macos/Mpv.framework" -output "$STAGE/pk-macos/xcframeworks/Mpv.xcframework" >/dev/null
xcodebuild -create-xcframework -framework "$STAGE/ios-arm64/Mpv.framework" -framework "$STAGE/iossim-arm64/Mpv.framework" \
  -output "$STAGE/pk-ios/xcframeworks/Mpv.xcframework" >/dev/null
tar -czf "$OUT/libmpv-macos.tar.gz" -C "$STAGE/pk-macos" xcframeworks
tar -czf "$OUT/libmpv-ios.tar.gz" -C "$STAGE/pk-ios" xcframeworks
echo "依赖的系统库（macOS arm64）："; otool -L "$STAGE/macos/Mpv.framework/Versions/A/Mpv" | tail -n +2 | awk '{print "  " $1}' | sort -u | head -40
ls -la "$OUT"/libmpv-*.tar.gz; (cd "$OUT" && shasum -a 256 libmpv-macos.tar.gz libmpv-ios.tar.gz)
