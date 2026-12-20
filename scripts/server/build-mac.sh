#!/bin/bash
# 在 Mac 上把 Hazel 服务器做成 App：把两种架构的包（scripts/server/package.sh macos-arm64 macos-x64 的产物）合成通用二进制，
# 组成「Hazel Server.app」，用 Developer ID 签名、公证，打成 dmg，再在本机起一遍自检。
#   scripts/server/build-mac.sh <版本号> <目录>
# <目录> 里要先放好 hazel-server-<版本>-macos-arm64.tar.gz 和 hazel-server-<版本>-macos-x64.tar.gz；
# 产物 HazelServer-<版本>.dmg 也放在这里。
# 签名 / 公证用的钥匙串和密钥同 scripts/desktop/build-mac.sh；钥匙串里没有 Developer ID 证书时只做临时签名（只能本机试，发不出去）。
# 自检（scripts/server/selftest.mjs）不弹窗口、不登记开机启动；数据和测试片都放在 <目录> 里，测完删掉。
set -euo pipefail
V="${1:?用法：build-mac.sh <版本号> <目录>}"; OUT="$(cd "${2:?目录}" && pwd)"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PORT=18997
W="$OUT/work"; rm -rf "$W"; mkdir -p "$W/arm64" "$W/x64"
tar -xzf "$OUT/hazel-server-$V-macos-arm64.tar.gz" -C "$W/arm64"
tar -xzf "$OUT/hazel-server-$V-macos-x64.tar.gz" -C "$W/x64"

echo "== 组 App"
APP="$W/Hazel Server.app"; C="$APP/Contents"; R="$C/Resources/hazel-server"
mkdir -p "$C/MacOS" "$C/Resources"
ditto "$W/arm64/hazel-server" "$R"
merge() {  # merge <相对路径> <目标>：两边的单架构程序合成通用二进制（已经是通用的就直接用）
  if lipo -archs "$W/arm64/$1" | grep -q " "; then cp "$W/arm64/$1" "$2"; else lipo -create "$W/arm64/$1" "$W/x64/$1" -output "$2"; fi
  lipo -archs "$2" | grep -q x86_64 && lipo -archs "$2" | grep -q arm64 || { echo "失败：$1 不是通用二进制"; exit 1; }
}
merge HazelServer "$C/MacOS/HazelServer"
for b in node ffmpeg ffprobe app/hazel-net; do merge "hazel-server/$b" "$R/$b"; done
chmod 755 "$C/MacOS/HazelServer" "$R/node" "$R/ffmpeg" "$R/ffprobe" "$R/app/hazel-net"
# 图标：用播放器那套图，配成 icns
IS="$W/AppIcon.iconset"; mkdir -p "$IS"; A="$ROOT/flutter_proto/macos/Runner/Assets.xcassets/AppIcon.appiconset"
cp "$A/app_icon_16.png" "$IS/icon_16x16.png";     cp "$A/app_icon_32.png" "$IS/icon_16x16@2x.png"
cp "$A/app_icon_32.png" "$IS/icon_32x32.png";     cp "$A/app_icon_64.png" "$IS/icon_32x32@2x.png"
cp "$A/app_icon_128.png" "$IS/icon_128x128.png";  cp "$A/app_icon_256.png" "$IS/icon_128x128@2x.png"
cp "$A/app_icon_256.png" "$IS/icon_256x256.png";  cp "$A/app_icon_512.png" "$IS/icon_256x256@2x.png"
cp "$A/app_icon_512.png" "$IS/icon_512x512.png";  cp "$A/app_icon_1024.png" "$IS/icon_512x512@2x.png"
iconutil -c icns "$IS" -o "$C/Resources/AppIcon.icns"
cat > "$C/Info.plist" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleName</key><string>Hazel Server</string>
<key>CFBundleDisplayName</key><string>Hazel Server</string>
<key>CFBundleIdentifier</key><string>direct.hazel.server</string>
<key>CFBundleExecutable</key><string>HazelServer</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$V</string>
<key>CFBundleVersion</key><string>$V</string>
<key>LSMinimumSystemVersion</key><string>11.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>LSApplicationCategoryType</key><string>public.app-category.video</string>
<key>NSLocalNetworkUsageDescription</key><string>Hazel Server asks your router to open a port, so your own devices can reach this server when you are away from home.</string>
<key>NSRemovableVolumesUsageDescription</key><string>Hazel Server reads the videos in the folder you chose.</string>
<key>NSNetworkVolumesUsageDescription</key><string>Hazel Server reads the videos in the folder you chose.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Hazel Server reads the videos in the folder you chose.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Hazel Server reads the videos in the folder you chose.</string>
<key>NSDesktopFolderUsageDescription</key><string>Hazel Server reads the videos in the folder you chose.</string>
</dict></plist>
XML

echo "== 签名"
KC="$HOME/Library/Keychains/hazel-signing.keychain-db"; ID=
if [ -f "$KC" ]; then
  security unlock-keychain -p "$(cat "$HOME/.appstoreconnect/hazel-keychain.pass")" "$KC"
  ID=$(security find-identity -v -p codesigning "$KC" | grep "Developer ID Application" | head -1 | awk '{print $2}')
fi
# node 的 V8 要现场生成机器码：加固运行时下得声明这两项（和 Node 官方包签名时带的一样）
cat > "$W/node.entitlements" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.cs.allow-jit</key><true/>
<key>com.apple.security.cs.allow-unsigned-executable-memory</key><true/>
</dict></plist>
XML
if [ -n "$ID" ]; then
  o=(--force --timestamp --options runtime --sign "$ID" --keychain "$KC")
  codesign "${o[@]}" --entitlements "$W/node.entitlements" "$R/node"
  codesign "${o[@]}" "$R/ffmpeg" "$R/ffprobe" "$R/app/hazel-net"
  codesign "${o[@]}" "$APP"
else
  echo "注意：签名钥匙串里没有 Developer ID 证书，用临时签名（发不出去，只能本机试）"
  codesign --force --sign - --entitlements "$W/node.entitlements" "$R/node"
  codesign --force --sign - "$R/ffmpeg" "$R/ffprobe" "$R/app/hazel-net"
  codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"

notarize() {  # 交公证并等结果（一般 1~5 分钟）
  local k; k=$(python3 -c 'import json,os;c=json.load(open(os.path.expanduser("~/.appstoreconnect/hazel.json")));print(c["keyId"],c["issuerId"])')
  set -- "$1" $k
  xcrun notarytool submit "$1" --key "$HOME/.appstoreconnect/private_keys/AuthKey_$2.p8" --key-id "$2" --issuer "$3" \
    --wait --timeout 30m --output-format json > "$W/notary.json"
  python3 -c 'import json,sys;r=json.load(open(sys.argv[1]));print("公证：",r.get("status"),r.get("id"));sys.exit(r.get("status")!="Accepted")' "$W/notary.json" || {
    xcrun notarytool log "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["id"])' "$W/notary.json")" \
      --key "$HOME/.appstoreconnect/private_keys/AuthKey_$2.p8" --key-id "$2" --issuer "$3" | head -60; return 1; }
}

echo "== 自检（在这台 Mac 上起一遍；不弹窗口、不登记开机启动）"
export HAZEL_SERVER_HOME="$OUT/test-home"
M="$OUT/test-media"; rm -rf "$HAZEL_SERVER_HOME" "$M"; mkdir -p "$M"
stop() { "$C/MacOS/HazelServer" --stop >/dev/null 2>&1 || true; }
trap 'stop; rm -rf "$HAZEL_SERVER_HOME" "$M"' EXIT
"$C/MacOS/HazelServer" --background --media "$M" --port $PORT > "$W/launcher.log" 2>&1 &
"$R/node" "$ROOT/scripts/server/selftest.mjs" "http://127.0.0.1:$PORT" "$M" "$R/ffmpeg" || { echo "—— server.log ——"; tail -30 "$HAZEL_SERVER_HOME/server.log" 2>/dev/null; echo "失败：自检没过"; exit 1; }
grep "^\[net\]" "$HAZEL_SERVER_HOME/server.log" | sed -E 's/([0-9]{1,3}\.){3}[0-9]{1,3}/IP/g' | head -6
stop
sleep 1
LEFT=$( (pgrep -f "$R/" || true) | wc -l | tr -d ' ')   # pgrep 找不到时退出码是 1，别让 set -e 当成失败
curl -s -m 2 -o /dev/null "http://127.0.0.1:$PORT/health" && { echo "失败：停不下来"; exit 1; }
[ "$LEFT" = 0 ] || { echo "失败：停止后还有 $LEFT 个进程留着"; pgrep -fl "$R/" | head -5; exit 1; }
echo "停止：服务器、远程直连组件、ffmpeg 都退干净了"
# Intel 那一半：装了 Rosetta 的话顺便跑一下
if arch -x86_64 /usr/bin/true 2>/dev/null; then
  arch -x86_64 "$R/node" -e 'console.log("Intel 版 node", process.version, process.arch)'
  arch -x86_64 "$R/ffmpeg" -v error -f lavfi -i testsrc=d=1:s=320x180 -c:v libx264 -f null - && echo "Intel 版 ffmpeg 能编码"
else echo "（这台 Mac 没装 Rosetta：Intel 那一半没法在这里跑，只确认了文件里有这个架构）"; fi
rm -rf "$HAZEL_SERVER_HOME" "$M"; trap - EXIT

DMG="$OUT/HazelServer-$V.dmg"; rm -f "$DMG"
if [ -n "$ID" ]; then
  echo "== 公证 App"
  ditto -c -k --keepParent "$APP" "$W/notarize.zip"
  notarize "$W/notarize.zip"; rm -f "$W/notarize.zip"
  xcrun stapler staple -q "$APP"
  spctl -a -t exec -vv "$APP" 2>&1 | head -2
fi
DMGROOT="$W/dmg"; mkdir -p "$DMGROOT"
ditto "$APP" "$DMGROOT/Hazel Server.app" && ln -s /Applications "$DMGROOT/Applications"
hdiutil create -quiet -volname "Hazel Server $V" -srcfolder "$DMGROOT" -ov -format ULFO "$DMG"
if [ -n "$ID" ]; then
  echo "== 公证 dmg"
  codesign --force --timestamp --sign "$ID" --keychain "$KC" "$DMG"
  notarize "$DMG"
  xcrun stapler staple -q "$DMG"
  spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 | head -2
fi
rm -rf "$W"
echo "SERVER_OK $DMG $(shasum -a 256 "$DMG" | cut -d' ' -f1) $(( $(stat -f %z "$DMG") / 1048576 )) MB"
