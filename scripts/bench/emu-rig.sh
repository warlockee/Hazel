#!/bin/bash
# 给安卓模拟器里的 App 搭一台「远处的服务器」：测速样片当片库的真实服务端（scripts/android/test-server.mjs），
# 前面隔一层带延迟、限速的转发（tc netem）。测速工具量的是「代理 + 原版 mpv」，这个用来看真 App（界面、播放页的重试、
# 观看历史）在差网络、断网时的表现——做法见 docs/perf.md「断网」一节。
#   emu-rig.sh up [往返延迟 ms，默认 100] [带宽 Mbit，默认 20]    模拟器里的地址：http://10.0.2.2:18096
#   emu-rig.sh code                                                连接码（装测试包时用 --dart-define=HAZEL_SMOKE_CODE=…）
#   emu-rig.sh down
# 要先有：镜像 hazel-bench（docker build -t hazel-bench scripts/bench）和 hazel-server（docker build -t hazel-server nas-backend），
# 样片目录 $W/lib/bench（make-samples.sh）。W 是工作目录，默认 ~/hazel-bench（环境变量 HAZEL_BENCH 可改）
set -u
W=${HAZEL_BENCH:-$HOME/hazel-bench}
SRC=$(realpath "$(dirname "$(realpath "$0")")/../..")
down() {
  docker rm -f hazel-emu-proxy hazel-emu-srv >/dev/null 2>&1
  docker network rm hazel-emu hazel-emu-back >/dev/null 2>&1
}
case "${1:-}" in
  down) down; echo down ;;
  code) docker exec hazel-emu-srv node -e 'console.log(require("/tmp/info.json").userCode)' ;;
  up)
    down
    # 片库只放四部（两种 MP4、两种 MKV）：够看了，服务端启动时不用扫十种
    mkdir -p "$W/emu-lib/bench"
    for f in h264-faststart.mp4 h264-mkv.mkv hevc.mkv h264-moov-end.mp4; do [ -e "$W/emu-lib/bench/$f" ] || ln "$W/lib/bench/$f" "$W/emu-lib/bench/$f"; done
    docker network create hazel-emu >/dev/null; docker network create hazel-emu-back >/dev/null
    docker run -d --name hazel-emu-srv --network hazel-emu-back -v "$SRC":/src:ro -v "$W/emu-lib":/media:ro -w /tmp --entrypoint node hazel-server:latest \
      /src/scripts/android/test-server.mjs --port 8080 --media /media --info /tmp/info.json >/dev/null
    for _ in $(seq 1 100); do docker exec hazel-emu-srv test -s /tmp/info.json 2>/dev/null && break; sleep 0.5; done
    cat > "$W/emu-nginx.conf" <<CONF
worker_processes 1;
events {}
http {
  access_log off;
  server { listen 18096; location / { proxy_pass http://hazel-emu-srv:8080; proxy_set_header Host \$http_host; proxy_http_version 1.1; proxy_set_header Connection ""; proxy_buffering off; proxy_read_timeout 300; } }
}
CONF
    # 转发那一层：出口网卡上加延迟、限速（只加在回给模拟器的方向，所以往返延迟 = 这个数）
    docker run -d --name hazel-emu-proxy --network hazel-emu --cap-add NET_ADMIN -p 18096:18096 -v "$W/emu-nginx.conf":/etc/nginx/nginx.conf:ro hazel-bench sleep infinity >/dev/null
    docker network connect hazel-emu-back hazel-emu-proxy
    docker exec -d hazel-emu-proxy nginx -g "daemon off;"
    docker exec hazel-emu-proxy tc qdisc add dev eth0 root netem delay "${2:-100}"ms rate "${3:-20}"mbit limit 250
    sleep 1
    docker exec hazel-emu-proxy sh -c 'tc qdisc show dev eth0 | cut -c1-80'
    curl -s -o /dev/null -w "health %{http_code} %{time_total}s\n" http://127.0.0.1:18096/health ;;
  *) sed -n 2,9p "$0"; exit 1 ;;
esac
