#!/bin/bash
# 把源站部署到 alien-hub 的 /data/hazel-web（幂等）：安装包、版本清单、安装脚本由它给；网页平时由 Cloudflare Worker 给，
# 改了网页还要发 Worker（node deploy/web/worker/build.mjs 打包、scripts/test-webworker.mjs 查过再发），只跑这个脚本访客看不到变化。
# releases/ 目录由 scripts/android/release.mjs 维护，这里不碰。
# 用法：deploy/web/deploy.sh [ssh 主机别名，默认 alien-hub]
set -euo pipefail
HOST="${1:-alien-hub}"
DIR=/data/hazel-web
cd "$(dirname "$0")"
ssh "$HOST" "mkdir -p $DIR/site/ios $DIR/releases"
scp -q compose.yml nginx.conf security.inc "$HOST:$DIR/"
# 速度页的数字必须是从测速的原始结果算出来的那一份（重跑过测速、忘了重新生成就不让发）
python3 ../../scripts/bench/speedpage.py --check >/dev/null || { echo "speed-data.js 和测速的原始结果对不上：先跑 scripts/bench/speedpage.py"; exit 1; }
# 开源说明页给的源码包，必须是照现在的编译脚本打的那一个，而且已经放到站上了（改了编译脚本、没重新打包就不让发）
SRC="hazel-libmpv-source-$(../../scripts/libmpv/source.sh --id).tar.xz"
grep -q "/releases/$SRC\"" site/open-source.html || { echo "open-source.html 给的不是现在这一版的源码包（$SRC）：先跑 scripts/libmpv/source.sh，再把页面里的文件名、大小、SHA-256 换掉"; exit 1; }
ssh "$HOST" "test -f $DIR/releases/$SRC" || { echo "站上还没有 $SRC：把 flutter_proto/dist/$SRC 拷到 $HOST:$DIR/releases/"; exit 1; }
scp -qr site/*.html site/*.js site/*.css site/*.png site/install.sh site/img site/font site/ios "$HOST:$DIR/site/"
ssh "$HOST" "cd $DIR && docker compose up -d --force-recreate 2>&1 | tail -3 && docker compose ps --format '{{.Name}} {{.Status}} {{.Ports}}'"
