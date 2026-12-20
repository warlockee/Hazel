#!/bin/bash
# 播放内核（libmpv）的源码包。mpv、FFmpeg 这些库按 LGPL 发布：成品发到哪儿，对应的源码也得能从我们这儿拿到。
# App 里那份 libmpv 用到的每个库——版本就是编译脚本里钉住的那个——加上我们的补丁、编译脚本和编法说明，打成一个包，
# 放到下载站的 releases/ 下；下载站的 /open-source 页给出链接（App 的「开源许可」页指向那一页）。
#
#   scripts/libmpv/source.sh --id         只打印这一版的编号：android/、desktop/ 两个目录（编译脚本和补丁）内容的指纹。
#                                         deploy/web/deploy.sh 拿它核对页面——改了编译脚本、没重新打包，就不让发
#   scripts/libmpv/source.sh [输出目录]   打包，默认放到 flutter_proto/dist/。要联网、git、xz；约两分钟，中间要 1G 左右的磁盘
#
# 包里：
#   README.txt                 各库的版本、提交号，怎么编，怎么把 App 里的换成自己编的
#   scripts/libmpv/            本目录（编译脚本、补丁）
#   src/<库>-<标签>/           各库在那个标签上的完整源码（编译时带子模块的，这里也带）
#   src/libmpv-android-video-build/   安卓沿用的 media-kit 编译脚本（固定在 android/build.sh 里写的那个提交）
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
ID="$(cd "$ROOT" && git ls-files scripts/libmpv/android scripts/libmpv/desktop | LC_ALL=C sort | xargs sha256sum | sha256sum | cut -c1-10)"
NAME="hazel-libmpv-source-$ID"
[ "${1:-}" = --id ] && { echo "$ID"; exit 0; }
OUT="${1:-$ROOT/flutter_proto/dist}"; mkdir -p "$OUT"
W="$(mktemp -d -p "$OUT" .src.XXXXXX)"; trap 'rm -rf "$W"' EXIT
S="$W/$NAME"; mkdir -p "$S/src" "$S/scripts"

# 编译脚本里钉住的版本，一行一个：名字 标签 地址 带不带子模块 哪边的编译用它。两边版本不一样的库两份都收
pins() {
  for s in android desktop; do
    grep -hE '^\s*get\s+\S+\s+\S+\s+https://' "$HERE/$s/build.sh" | awk -v s="$s" '{ print $2, $3, $4, ($0 ~ /--recursive/ ? "r" : "-"), s }'
  done | LC_ALL=C sort | awk '
    { k = $1 " " $2 " " $3 " " $4
      if (k == pk) who = "all builds"
      else { if (pk != "") print pk, who; who = ($5 == "android" ? "Android build" : "desktop and iPhone builds") }
      pk = k }
    END { if (pk != "") print pk, who }'
}
UPSTREAM="$(grep -oE '^UPSTREAM=[0-9a-f]{40}' "$HERE/android/build.sh" | cut -d= -f2)"
[ -n "$UPSTREAM" ] || { echo "android/build.sh 里没找到 UPSTREAM" >&2; exit 1; }

echo "取源码…"
while read -r n tag url r who; do
  ( git clone -q --depth 1 --branch "$tag" $([ "$r" = r ] && echo "--recursive --shallow-submodules") "$url" "$S/src/$n-$tag" 2>"$W/$n-$tag.err" \
      || { echo "取不到 $n $tag：$(tail -1 "$W/$n-$tag.err")" >&2; exit 1; } ) &
done < <(pins)
( mkdir "$S/src/libmpv-android-video-build" && cd "$S/src/libmpv-android-video-build" && git init -q \
    && git fetch -q --depth 1 https://github.com/media-kit/libmpv-android-video-build "$UPSTREAM" && git checkout -q FETCH_HEAD ) &
fail=0; for j in $(jobs -p); do wait "$j" || fail=1; done
[ "$fail" = 0 ] || { echo "有库没取下来" >&2; exit 1; }

git -C "$ROOT" archive HEAD scripts/libmpv/android scripts/libmpv/desktop | tar -x -C "$S"
[ "$(cd "$S" && find scripts/libmpv -type f | LC_ALL=C sort | xargs sha256sum | sha256sum | cut -c1-10)" = "$ID" ] \
  || { echo "scripts/libmpv 里有没提交的改动：包里收的是提交过的那一份，编号却是按工作区算的。先提交再打包" >&2; exit 1; }

ver() { pins | awk -v n="$1" '$1 == n { sub(/^[vn]/, "", $2); print $2; exit }'; }
{
cat <<EOF
Hazel player core (libmpv): source code
=======================================

Hazel (https://get.hazel.direct) plays video with libmpv: mpv $(ver mpv) with FFmpeg $(ver ffmpeg) and the other
libraries listed below, linked into one shared library that the app loads at run time (libmpv.so on
Android, libmpv-2.dll on Windows, Mpv.framework on macOS and on iPhone / iPad).

mpv, FFmpeg, GNU FriBidi and libplacebo are distributed under the GNU Lesser General Public License
(FFmpeg as configured here: version 3 or later; the others: version 2.1 or later). This archive is the
complete source code of that library as built for Hazel: every component at exactly the version that was
compiled, the patches applied to them, and the scripts that configure and build them. The license of
each component is in its own directory; all of them are also shown in the app (Me > Open-source licenses).

Source archive $ID  (the fingerprint of scripts/libmpv/android and scripts/libmpv/desktop)

Contents
--------
  scripts/libmpv/android/    build.sh builds libmpv.so for the four Android ABIs. It uses the media-kit
                             build scripts (src/libmpv-android-video-build) with buildscripts.patch
                             applied, and applies mpv.patch to mpv.
  scripts/libmpv/desktop/    build.sh builds one target (macOS, iPhone / iPad, iOS simulator, Windows);
                             it applies patches/*.patch. apple.sh and windows.sh run it for every
                             target and package the result. flavor.txt lists the FFmpeg components.
  src/<name>-<tag>/          each component, cloned from the tag below (with its submodules where the
                             build uses them)

Components
----------
EOF
while read -r n tag url r who; do
  printf '  %-11s %-11s %s\n  %23s commit %s  (%s)\n' "$n" "$tag" "${url%.git}" "" "$(git -C "$S/src/$n-$tag" rev-parse HEAD)" "$who"
done < <(pins)
printf '  %-23s %s\n  %23s commit %s  (Android build scripts)\n' libmpv-android-video-build https://github.com/media-kit/libmpv-android-video-build "" "$UPSTREAM"
cat <<'EOF'

"Android build" is scripts/libmpv/android/build.sh; "desktop and iPhone builds" is
scripts/libmpv/desktop/build.sh (macOS, iPhone / iPad, Windows). zlib and win-iconv are built for
Windows only; the other systems provide their own.

How it is built
---------------
FFmpeg is configured with --disable-gpl --disable-nonfree --enable-version3 and a fixed list of
decoders, demuxers, parsers and protocols; mpv with -Dgpl=false -Dlibmpv=true -Dcplayer=false. The full
command lines are in the build scripts; the header comment of each script says what it needs (Android:
Linux, Docker and the Android NDK; Apple targets: a Mac with Xcode; Windows: Linux with Docker, mingw
cross build).

The scripts fetch the same tags from the upstream repositories. To build from this archive instead, put
each src/<name>-<tag> where the script expects its checkout before running it:
  desktop / iPhone   <work dir>/src/<name>
  Android            <work dir>/build/buildscripts/deps/<name>   (and src/libmpv-android-video-build
                     as <work dir>/build, with buildscripts.patch applied)

Using your own build in the app
-------------------------------
The app does not check which libmpv it loads. Build yours with these scripts (or any libmpv with the
same API version) and put it in place of ours:
  Windows   replace libmpv-2.dll next to Hazel.exe
  macOS     replace Hazel.app/Contents/Frameworks/Mpv.framework, then sign the app again
            (codesign --force --deep -s - Hazel.app)
  Android   replace lib/<abi>/libmpv.so inside the .apk, then zipalign and sign it with your own key
  iPhone    replace Frameworks/Mpv.framework inside the .ipa, then sign it with your own certificate

Questions: https://get.hazel.direct/support
EOF
} > "$S/README.txt"

echo "打包…"
A="$OUT/$NAME.tar.xz"
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime='2026-01-01 00:00Z' --exclude=.git -cf - -C "$W" "$NAME" | xz -6 -T4 > "$A.tmp"
mv "$A.tmp" "$A"
echo "$A"
echo "  $(stat -c %s "$A") 字节  sha256 $(sha256sum "$A" | cut -d' ' -f1)"
