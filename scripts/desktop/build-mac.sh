#!/bin/bash
# 在自己的 Mac 上构建 macOS 版并做冒烟测试（和 .github/workflows/desktop.yml 的 macos 任务同样的步骤）。
# 发版脚本 `release.mjs --mac-host <ssh 别名>` 通过 ssh 调这个脚本；也可以在 Mac 上直接跑：
#
#   scripts/desktop/build-mac.sh <版本号> [输出目录]
#
# 产物：<输出目录>/Hazel-<版本>-macos.zip（应用内更新用）、Hazel-<版本>.dmg（第一次安装用）、smoke/（测试记录）。
# 冒烟测试用改了 bundle id 的副本（com.aimesh.player.smoke），数据目录和设置都和真装的榛子分开，每次先清空：
# 所以每次都会走一遍硬件渲染（CI 的虚拟机没有显卡，测不到这条路），崩了或退回软件渲染都算失败。
# 测试时屏幕上会弹出一个榛子窗口，大约半分钟后自动关掉。
#
# 签名：签名钥匙串（~/Library/Keychains/hazel-signing.keychain-db）里有「Developer ID Application」证书时，
# 用它签名（hardened runtime）并交苹果公证、把公证票据钉进 app 和 dmg：用户第一次打开不会被拦。
# 公证用 App Store Connect API key（~/.appstoreconnect/hazel.json + private_keys/）。没有证书就退回临时签名（ad-hoc）。
# 冒烟测试的副本也用同样的证书和选项重签，hardened runtime 下能不能放视频也一起测到。
#
# Mac App Store 版：HAZEL_STORE=1 scripts/desktop/build-mac.sh <版本号> [输出目录]
# 不查更新、不带内置服务器地址；开沙盒（Runner/Store.entitlements），用「Apple Distribution」证书签名、带上架描述文件
# （~/.appstoreconnect/hazel-macstore.provisionprofile，asc.mjs store … MAC_APP_STORE 生成），再用安装器证书打成
# Hazel-<版本>-macstore.pkg（传 App Store Connect 用）。不公证、不出 zip / dmg。冒烟测试的副本同样开沙盒。
set -euo pipefail
V="${1:?用法：build-mac.sh <版本号> [输出目录]}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$(mkdir -p "${2:-$ROOT/flutter_proto/dist}" && cd "${2:-$ROOT/flutter_proto/dist}" && pwd)"
export PATH="$HOME/.local/opt/flutter/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
PORT=18093
STORE="${HAZEL_STORE:-}"; ST=
cd "$ROOT/flutter_proto"

P=$(sed -n 's/^version: *\([0-9.]*\)+.*/\1/p' pubspec.yaml)
[ "$P" = "$V" ] || { echo "pubspec 版本 $P 和要构建的 $V 不一致"; exit 1; }
WANT_FLUTTER=$(sed -n 's/^ *FLUTTER_VERSION: *"\{0,1\}\([0-9.]*\)"\{0,1\}/\1/p' "$ROOT/.github/workflows/desktop.yml" | head -1)
HAVE_FLUTTER=$(flutter --version 2>/dev/null | sed -n 's/^Flutter \([0-9.]*\).*/\1/p')
[ -z "$WANT_FLUTTER" ] || [ "$WANT_FLUTTER" = "$HAVE_FLUTTER" ] || echo "注意：这台 Mac 的 Flutter 是 ${HAVE_FLUTTER}，CI 用的是 ${WANT_FLUTTER}"

echo "== 构建 $V"
flutter pub get >/dev/null
flutter build macos --release ${STORE:+--dart-define=HAZEL_STORE=true}
APP=build/macos/Build/Products/Release/Hazel.app
lipo -info "$APP/Contents/MacOS/Hazel"
echo "== 网络核心（远程直连）"
"$ROOT/scripts/net/build-apple.sh" macos "$APP/Contents/Frameworks/libhazelnet.dylib"
cp "$ROOT/flutter_proto/macos/Runner/PrivacyInfo.xcprivacy" "$APP/Contents/Resources/"   # 隐私清单（App Store 要）
/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist" | grep -qx com.aimesh.player || { echo "bundle id 不是 com.aimesh.player"; exit 1; }
/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist"
KC="$HOME/Library/Keychains/hazel-signing.keychain-db"
ID=
if [ -f "$KC" ]; then
  security unlock-keychain -p "$(cat "$HOME/.appstoreconnect/hazel-keychain.pass")" "$KC"
  ID=$(security find-identity -v -p codesigning "$KC" | grep "Developer ID Application" | head -1 | awk '{print $2}')
fi
ENT="$ROOT/flutter_proto/macos/Runner/Release.entitlements"
DEVID="$ID"
if [ -n "$STORE" ]; then
  PROFILE="$HOME/.appstoreconnect/hazel-macstore.provisionprofile"
  [ -f "$PROFILE" ] || { echo "没有上架描述文件 $PROFILE"; exit 1; }
  ID=$(security find-identity -v -p codesigning "$KC" | grep "Apple Distribution" | head -1 | awk '{print $2}')
  IID=$(security find-identity -v "$KC" | grep "Mac Developer Installer" | head -1 | awk '{print $2}')
  [ -n "$ID" ] && [ -n "$IID" ] || { echo "签名钥匙串里缺 Apple Distribution 或安装器证书"; exit 1; }
  ST=$(mktemp -d)
  security cms -D -i "$PROFILE" > "$ST/profile.plist"
  TEAM=$(/usr/libexec/PlistBuddy -c "Print :TeamIdentifier:0" "$ST/profile.plist")
  SANDBOX_ENT="$ROOT/flutter_proto/macos/Runner/Store.entitlements"
  cp "$SANDBOX_ENT" "$ST/store.entitlements"
  /usr/libexec/PlistBuddy -c "Add :com.apple.application-identifier string $TEAM.com.aimesh.player" \
    -c "Add :com.apple.developer.team-identifier string $TEAM" "$ST/store.entitlements"
  ENT="$ST/store.entitlements"
  cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
fi
# 由内到外签：库 → framework → app；app 带 entitlements
sign_app() {
  local app="$1"
  if [ -z "$ID" ]; then codesign --force --deep --sign - "$app"; return; fi
  local o=(--force --timestamp --options runtime --sign "$ID" --keychain "$KC")
  find "$app/Contents" -type f \( -name "*.dylib" -o -name "*.so" \) -print0 | xargs -0 -n 20 codesign "${o[@]}"
  find "$app/Contents/Frameworks" -depth -type d -name "*.framework" -print0 | xargs -0 -n 20 codesign "${o[@]}"
  codesign "${o[@]}" --entitlements "$ENT" "$app"
}
notarize() {  # 交公证并等结果（一般 1~5 分钟）
  local k; k=$(python3 -c 'import json,os;c=json.load(open(os.path.expanduser("~/.appstoreconnect/hazel.json")));print(c["keyId"],c["issuerId"])')
  set -- "$1" $k
  xcrun notarytool submit "$1" --key "$HOME/.appstoreconnect/private_keys/AuthKey_$2.p8" --key-id "$2" --issuer "$3" \
    --wait --timeout 30m --output-format json > "$OUT/notary.json"
  python3 -c 'import json,sys;r=json.load(open(sys.argv[1]));print("公证：",r.get("status"),r.get("id"));sys.exit(r.get("status")!="Accepted")' "$OUT/notary.json" || {
    xcrun notarytool log "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["id"])' "$OUT/notary.json")" \
      --key "$HOME/.appstoreconnect/private_keys/AuthKey_$2.p8" --key-id "$2" --issuer "$3" | head -60; return 1; }
}
sign_app "$APP"
codesign --verify --deep --strict "$APP"
if [ -n "$STORE" ]; then
  rm -f "$OUT/Hazel-$V-macstore.pkg"
  productbuild --component "$APP" /Applications --sign "$IID" --keychain "$KC" "$OUT/Hazel-$V-macstore.pkg" | tail -1
  pkgutil --check-signature "$OUT/Hazel-$V-macstore.pkg" | sed -n '2,3p'
elif [ -n "$ID" ]; then
  echo "== 公证 app（Developer ID）"
  ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
  notarize "$OUT/notarize.zip"; rm -f "$OUT/notarize.zip"
  xcrun stapler staple -q "$APP"
  spctl -a -t exec -vv "$APP" 2>&1 | head -3
else
  echo "注意：签名钥匙串里没有 Developer ID 证书，用临时签名（用户第一次打开要右键 → 打开）"
fi
if [ -z "$STORE" ]; then
rm -f "$OUT/Hazel-$V-macos.zip" "$OUT/Hazel-$V.dmg"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/Hazel-$V-macos.zip"
DMGROOT=$(mktemp -d)
ditto "$APP" "$DMGROOT/Hazel.app" && ln -s /Applications "$DMGROOT/Applications"
hdiutil create -quiet -volname "榛子 Hazel $V" -srcfolder "$DMGROOT" -ov -format UDZO "$OUT/Hazel-$V.dmg"
rm -rf "$DMGROOT"
if [ -n "$ID" ]; then
  echo "== 公证 dmg"
  codesign --force --timestamp --sign "$ID" --keychain "$KC" "$OUT/Hazel-$V.dmg"
  notarize "$OUT/Hazel-$V.dmg"
  xcrun stapler staple -q "$OUT/Hazel-$V.dmg"
  spctl -a -t open --context context:primary-signature -vv "$OUT/Hazel-$V.dmg" 2>&1 | head -3
fi
fi

echo "== 冒烟测试（从 zip 解出来的副本，bundle id 改成 com.aimesh.player.smoke）"
SM="$OUT/smoke"; rm -rf "$SM"; mkdir -p "$SM"
X=$(mktemp -d)
SAPP="$X/Hazel.app"
DATA="$HOME/Library/Application Support/com.aimesh.player.smoke"
PLAY="$SM/play.txt"
if [ -n "$STORE" ]; then
  # 沙盒版的副本：上架证书签的包本机跑不了（要苹果再签一道），这里用 Developer ID 签，沙盒权限一模一样。
  # 沙盒里的应用只能写自己的容器，测试结果和数据目录都在容器里。
  ditto "$APP" "$SAPP"; rm -f "$SAPP/Contents/embedded.provisionprofile"
  ID="$DEVID"; ENT="$SANDBOX_ENT"
  BOX="$HOME/Library/Containers/com.aimesh.player.smoke/Data"
  DATA="$BOX/Library/Application Support/com.aimesh.player.smoke"
  PLAY="$BOX/tmp/hazel-play.txt"
else
  ditto -x -k "$OUT/Hazel-$V-macos.zip" "$X"
fi
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.aimesh.player.smoke" "$SAPP/Contents/Info.plist"
sign_app "$SAPP" 2>/dev/null
rm -rf "$DATA"; rm -f "$PLAY"; defaults delete com.aimesh.player.smoke >/dev/null 2>&1 || true

SERVER_PID=; APP_PID=
cleanup() {
  [ -n "$APP_PID" ] && kill "$APP_PID" 2>/dev/null || true
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null || true
  [ "$PLAY" = "$SM/play.txt" ] || cp "$PLAY" "$SM/play.txt" 2>/dev/null || true
  cp "$DATA/crash.log" "$SM/" 2>/dev/null || true
  ls -t ~/Library/Logs/DiagnosticReports/Hazel* 2>/dev/null | head -1 | xargs -I{} cp {} "$SM/" 2>/dev/null || true
  rm -rf "$X" ${ST:+"$ST"}
}
trap cleanup EXIT

# 带上网络组件，服务器才肯分享（牵线地址指到不存在的地方：测试里不往外连）
T="$HOME/hazel-out/tools"; GO="${HAZEL_GO:-$T/go/bin/go}"; [ -x "$GO" ] || GO=go   # 和 scripts/net/build-apple.sh 用同一套
(cd "$ROOT/net/cmd/hazel-net" && { [ "$GO" = go ] || export GOPATH="$T/gopath" GOCACHE="$T/gocache" GOMODCACHE="$T/gopath/pkg/mod"; } && CGO_ENABLED=0 "$GO" build -o "$SM/hazel-net" .)
HAZEL_NET_BIN="$SM/hazel-net" HAZEL_NET_BROKER=127.0.0.1:9 HAZEL_NET_STUN= HAZEL_NET_MAP=off HAZEL_NET_PORT=18097 node "$ROOT/scripts/android/test-server.mjs" --port $PORT --quick --info "$SM/server.json" > "$SM/server.log" 2>&1 &
SERVER_PID=$!; disown
for i in $(seq 180); do [ -f "$SM/server.json" ] && break; sleep 1; done
[ -f "$SM/server.json" ] || { tail "$SM/server.log"; echo "测试服务器没起来"; exit 1; }
CODE=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["userCode"])' "$SM/server.json")

# 这台 Mac 是用户平时在用的电脑：测试窗口被别的窗口挡住时系统会降低它的刷新，偶尔放不起来（应用活着、视频已加载）。
# 这种情况重开一次；真闪退（进程没了）不重试。
for attempt in 1 2; do
  HAZEL_SMOKE_SERVER=http://127.0.0.1:$PORT HAZEL_SMOKE_CODE="$CODE" HAZEL_SMOKE_OUT="$PLAY" \
    "$SAPP/Contents/MacOS/Hazel" > "$SM/app.log" 2>&1 &
  APP_PID=$!; disown
  for i in $(seq 90); do
    grep -q '^playing' "$PLAY" 2>/dev/null && break
    kill -0 $APP_PID 2>/dev/null || break
    sleep 1
  done
  grep -q '^playing' "$PLAY" 2>/dev/null && break
  kill -0 $APP_PID 2>/dev/null || break
  [ "$attempt" = 1 ] || break
  echo "第一次没放起来（应用还活着），重开一次"; kill $APP_PID 2>/dev/null || true; sleep 2
done
# 放起来以后应用等 3 秒确认硬件渲染没问题，写 hwaccel_ok
for i in $(seq 10); do [ -f "$DATA/hwaccel_ok" ] && break; kill -0 $APP_PID 2>/dev/null || break; sleep 1; done
ALIVE=no; kill -0 $APP_PID 2>/dev/null && ALIVE=yes
cat "$PLAY" 2>/dev/null || true
grep -q '^playing' "$PLAY" 2>/dev/null || { echo "失败：没放起来（应用还在运行：${ALIVE}）"; tail -20 "$SM/app.log"; exit 1; }
grep -q '^net ok 52' "$PLAY" || { echo "失败：网络核心（libhazelnet.dylib）没加载"; exit 1; }
grep -Eq '^core ffmpeg n?7\.' "$PLAY" || { echo "失败：播放内核不是 FFmpeg 7（Mpv.framework 没换成自己编的？）"; exit 1; }
for i in $(seq 25); do grep -q "^share" "$PLAY" && break; sleep 1; done; grep "^share" "$PLAY" || true
grep -q "^share ok" "$PLAY" || { echo "失败：分享没成（点「分享 → 生成链接 → 复制」以后剪贴板里不是一条链接）"; exit 1; }
[ "$ALIVE" = yes ] || { echo "失败：放起来以后应用退出了"; exit 1; }
[ -f "$DATA/hwaccel_ok" ] || { echo "失败：硬件渲染没确认（hwaccel_ok 没写）"; exit 1; }
[ ! -f "$DATA/hwaccel_off" ] || { echo "失败：退回了软件渲染"; exit 1; }
[ -z "$STORE" ] || { codesign -d --entitlements :- "$SAPP" 2>/dev/null | grep -q app-sandbox && [ -d "$BOX" ] || { echo "失败：没在沙盒里跑"; exit 1; }; echo "沙盒：开着（容器 ${BOX}）"; }
echo "冒烟测试通过：放起来了，硬件渲染正常"
ls -la "$OUT"
