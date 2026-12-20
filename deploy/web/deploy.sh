#!/bin/bash
# 把下载站部署到 alien-hub 的 /data/hazel-web（幂等）。releases/ 目录由 scripts/android/release.mjs 维护，这里不碰。
# 用法：deploy/web/deploy.sh [ssh 主机别名，默认 alien-hub]
set -euo pipefail
HOST="${1:-alien-hub}"
DIR=/data/hazel-web
cd "$(dirname "$0")"
ssh "$HOST" "mkdir -p $DIR/site/ios $DIR/releases"
scp -q compose.yml nginx.conf security.inc "$HOST:$DIR/"
# index.html 里的 app.js 带上内容哈希：浏览器（尤其 iOS Safari）会拿缓存里的旧脚本配新页面
V=$(cat site/app.js site/qr.js site/lang.js | sha256sum | cut -c1-10)
J=$(cat site/join.js site/qr.js site/lang.js | sha256sum | cut -c1-10)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed "s|src=\"app.js\"|src=\"app.js?v=$V\"|" site/index.html > "$T/index.html"
grep -q "app.js?v=$V" "$T/index.html" || { echo "index.html 里没找到 app.js 的引用"; exit 1; }
S=$(cat site/server.js site/lang.js | sha256sum | cut -c1-10)
sed "s|src=\"server.js\"|src=\"server.js?v=$S\"|" site/server.html > "$T/server.html"
grep -q "server.js?v=$S" "$T/server.html" || { echo "server.html 里没找到 server.js 的引用"; exit 1; }
sed "s|src=\"join.js\"|src=\"join.js?v=$J\"|" site/join.html > "$T/join.html"
grep -q "join.js?v=$J" "$T/join.html" || { echo "join.html 里没找到 join.js 的引用"; exit 1; }
# 速度页的数字必须是从测速的原始结果算出来的那一份（重跑过测速、忘了重新生成就不让发）
python3 ../../scripts/bench/speedpage.py --check >/dev/null || { echo "speed-data.js 和测速的原始结果对不上：先跑 scripts/bench/speedpage.py"; exit 1; }
P=$(cat site/speed.js site/speed-data.js site/lang.js | sha256sum | cut -c1-10)
sed "s|src=\"speed.js\"|src=\"speed.js?v=$P\"|" site/speed.html > "$T/speed.html"
grep -q "speed.js?v=$P" "$T/speed.html" || { echo "speed.html 里没找到 speed.js 的引用"; exit 1; }
# 开源说明页给的源码包，必须是照现在的编译脚本打的那一个，而且已经放到站上了（改了编译脚本、没重新打包就不让发）
SRC="hazel-libmpv-source-$(../../scripts/libmpv/source.sh --id).tar.xz"
grep -q "/releases/$SRC\"" site/open-source.html || { echo "open-source.html 给的不是现在这一版的源码包（$SRC）：先跑 scripts/libmpv/source.sh，再把页面里的文件名、大小、SHA-256 换掉"; exit 1; }
ssh "$HOST" "test -f $DIR/releases/$SRC" || { echo "站上还没有 $SRC：把 flutter_proto/dist/$SRC 拷到 $HOST:$DIR/releases/"; exit 1; }
scp -q "$T/index.html" "$T/join.html" "$T/server.html" "$T/speed.html" site/open-source.html site/speed.js site/speed-data.js site/server.js site/app.js site/qr.js site/lang.js site/join.js site/ios-registered.html site/privacy.html site/support.html site/install.sh "$HOST:$DIR/site/"
ssh "$HOST" "mkdir -p $DIR/site/img" && scp -q site/img/*.jpg "$HOST:$DIR/site/img/"
scp -q site/ios/enroll.mobileconfig "$HOST:$DIR/site/ios/"
ssh "$HOST" "cd $DIR && docker compose up -d --force-recreate 2>&1 | tail -3 && docker compose ps --format '{{.Name}} {{.Status}} {{.Ports}}'"
