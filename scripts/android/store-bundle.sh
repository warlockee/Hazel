#!/bin/bash
# 出 Google Play 用的安装包（.aab）：应用商店版——不查更新、不带内置服务器地址、没有「安装未知应用」权限。
#   scripts/android/store-bundle.sh            → release-out/Hazel-<版本>-play.aab
# 在 w2080 上构建（那边没有发布密钥，出来是调试签名），拉回来以后在本机换成发布密钥的签名；密钥不离开这台机器。
# 出完自己核对：只有一个签名、没有 REQUEST_INSTALL_PACKAGES、所有 .so 按 16 KB 内存页对齐（Google Play 的硬要求）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
source scripts/android/env.sh
export PATH="$HOME/.local/bin:$PATH"
V=$(sed -n 's/^version: *\([0-9.]*\)+.*/\1/p' flutter_proto/pubspec.yaml)
KD="$HOME/.hazel"
[ -f "$KD/keystore.properties" ] && [ -f "$KD/release.keystore" ] || { echo "没有发布密钥（$KD）"; exit 1; }
OUT="$ROOT/release-out/Hazel-$V-play.aab"
mkdir -p "$ROOT/release-out"

echo "== 构建 v$V（w2080）"
w2080 run -- bash -c 'cd flutter_proto && flutter pub get >/dev/null && ORG_GRADLE_PROJECT_hazelStore=true flutter build appbundle --release --dart-define=HAZEL_STORE=true --dart-define=HAZEL_SERVER= 2>&1 | tail -3; for p in $(jps | grep -i gradle | cut -d" " -f1); do kill "$p"; done' </dev/null
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
rsync -az "w2080:${ROOT#$HOME/}/flutter_proto/build/app/outputs/bundle/release/app-release.aab" "$T/in.aab"

echo "== 换签名"
python3 - "$T/in.aab" "$T/out.aab" <<'PY'
import sys, zipfile
src, dst = sys.argv[1:]
with zipfile.ZipFile(src) as a, zipfile.ZipFile(dst, "w") as b:
    for i in a.infolist():
        n = i.filename
        if n.startswith("META-INF/") and n.rsplit(".", 1)[-1] in ("SF", "RSA", "DSA", "EC", "MF"): continue
        b.writestr(i, a.read(n), compress_type=i.compress_type)
PY
kp() { sed -n "s/^$1=//p" "$KD/keystore.properties" | tr -d '\r'; }
export H_SP="$(kp storePassword)" H_KP="$(kp keyPassword)"
jarsigner -keystore "$KD/release.keystore" -storepass:env H_SP -keypass:env H_KP -sigalg SHA256withRSA -digestalg SHA-256 "$T/out.aab" "$(kp keyAlias)" >/dev/null
unset H_SP H_KP
jarsigner -verify "$T/out.aab" | grep -q "jar verified" || { echo "签名验证没过"; exit 1; }
[ "$(unzip -l "$T/out.aab" | grep -cE 'META-INF/.*\.(RSA|DSA|EC)$')" = 1 ] || { echo "签名不是正好一个"; exit 1; }

echo "== 核对"
mkdir "$T/x" && unzip -q "$T/out.aab" 'base/lib/*' 'base/manifest/*' -d "$T/x"
if strings -a "$T/x/base/manifest/AndroidManifest.xml" | grep -q REQUEST_INSTALL_PACKAGES; then echo "清单里还有 REQUEST_INSTALL_PACKAGES"; exit 1; fi
bad=0
for so in "$T"/x/base/lib/*/*.so; do
  # 每个 LOAD 段的对齐都要 ≥ 0x4000
  min=$(readelf -lW "$so" | awk '$1=="LOAD"{print strtonum($NF)}' | sort -n | head -1)
  [ "${min:-0}" -ge 16384 ] || { echo "没按 16 KB 对齐：${so#$T/x/base/lib/}（$min）"; bad=1; }
done
[ "$bad" = 0 ] || exit 1
echo "库 $(ls "$T"/x/base/lib/*/*.so | wc -l) 个，全部按 16 KB 对齐；架构：$(ls "$T/x/base/lib" | tr '\n' ' ')"
mv "$T/out.aab" "$OUT"
ls -la "$OUT"; sha256sum "$OUT" | cut -c1-16
