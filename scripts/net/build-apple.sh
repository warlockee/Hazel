#!/bin/bash
# 把网络核心（/net）编成苹果平台的动态库，在 Mac 上跑。
#
#   scripts/net/build-apple.sh macos  <输出文件 libhazelnet.dylib>     通用二进制（arm64 + x86_64）
#   scripts/net/build-apple.sh ios    <输出目录>                        生成 <目录>/hazelnet.framework（真机 arm64）
#   scripts/net/build-apple.sh iossim <输出目录>                        同上，模拟器（arm64）
#
# 放进应用的 Frameworks 目录后再签名（build-mac.sh / build-ipa.sh 已经会签那里面的库）。
# iOS 上 Go 只能编静态库，这里再把它链接成动态 framework，这样 App 这边不用改 Xcode 工程。
# 需要 Go：PATH 里的，或 HAZEL_GO 指定的，或 ~/hazel-out/tools/go（工具链缓存也放在 ~/hazel-out/tools 下，不碰别处）。
set -euo pipefail
KIND="${1:?用法：build-apple.sh macos|ios|iossim <输出>}"; OUT="${2:?缺输出路径}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac   # 下面要换目录，先把输出路径变成绝对的
TOOLS="${HAZEL_TOOLS:-$HOME/hazel-out/tools}"
GO="${HAZEL_GO:-}"
[ -n "$GO" ] || { [ -x "$TOOLS/go/bin/go" ] && GO="$TOOLS/go/bin/go"; } || GO="$(command -v go || true)"
[ -n "$GO" ] || { echo "没有 Go 工具链（装到 $TOOLS/go，或设 HAZEL_GO）"; exit 3; }
if [ "$GO" = "$TOOLS/go/bin/go" ]; then export GOPATH="$TOOLS/gopath" GOCACHE="$TOOLS/gocache" GOMODCACHE="$TOOLS/gopath/pkg/mod"; fi
export CGO_ENABLED=1 GOFLAGS=-trimpath
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cd "$ROOT/net"

case "$KIND" in
macos)
  MIN=13.0   # Go 运行时要求的最低版本；更老的系统上库加载不了，App 照常运行，只是没有远程直连
  for a in arm64 amd64; do
    c=$a; [ $a = amd64 ] && c=x86_64
    GOOS=darwin GOARCH=$a CC="clang -arch $c" CGO_CFLAGS="-mmacosx-version-min=$MIN" CGO_LDFLAGS="-mmacosx-version-min=$MIN" \
      "$GO" build -tags app -buildmode=c-shared -ldflags "-s -w" -o "$T/$a.dylib" ./mobile
  done
  mkdir -p "$(dirname "$OUT")"
  lipo -create "$T/arm64.dylib" "$T/amd64.dylib" -output "$OUT"
  install_name_tool -id @rpath/libhazelnet.dylib "$OUT"
  lipo -info "$OUT"
  ;;
ios|iossim)
  MIN=13.0
  if [ "$KIND" = ios ]; then SDK=iphoneos; TARGET="arm64-apple-ios$MIN"; else SDK=iphonesimulator; TARGET="arm64-apple-ios$MIN-simulator"; fi
  SYSROOT=$(xcrun --sdk $SDK --show-sdk-path); CLANG=$(xcrun --sdk $SDK -f clang)
  FLAGS="-target $TARGET -isysroot $SYSROOT"
  GOOS=ios GOARCH=arm64 CC="$CLANG" CGO_CFLAGS="$FLAGS" CGO_LDFLAGS="$FLAGS" \
    "$GO" build -tags app -buildmode=c-archive -ldflags "-s -w" -o "$T/libhazelnet.a" ./mobile
  FW="$OUT/hazelnet.framework"; rm -rf "$FW"; mkdir -p "$FW"
  "$CLANG" $FLAGS -dynamiclib -Wl,-all_load "$T/libhazelnet.a" -framework CoreFoundation -framework Security -lresolv \
    -install_name @rpath/hazelnet.framework/hazelnet -Wl,-dead_strip_dylibs -o "$FW/hazelnet"
  cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>hazelnet</string>
  <key>CFBundleIdentifier</key><string>com.aimesh.player.hazelnet</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>hazelnet</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>MinimumOSVersion</key><string>$MIN</string>
  <key>CFBundleSupportedPlatforms</key><array><string>$([ "$KIND" = ios ] && echo iPhoneOS || echo iPhoneSimulator)</string></array>
</dict></plist>
PLIST
  plutil -convert binary1 "$FW/Info.plist"
  lipo -info "$FW/hazelnet"; ls -la "$FW/hazelnet" | awk '{print $5" bytes"}'
  ;;
*) echo "不认识的目标：$KIND"; exit 2 ;;
esac
BIN="$OUT"; [ -n "${FW:-}" ] && BIN="$FW/hazelnet"; nm -gU "$BIN" 2>/dev/null | grep -c " _Hazel" | sed 's/^/导出的 Hazel 函数：/'
