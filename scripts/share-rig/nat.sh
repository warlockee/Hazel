#!/bin/bash
# 真的 Chrome 在各种路由器后面，直连家里那台。网络搭法用打洞实验台（net/lab/lab.sh）里的。
#   nat.sh <二进制目录> <片子目录> <node 目录> <ffmpeg 目录> <lab.sh> [家里 看的人 | switch]
cd "$(dirname "$0")/../.."; R=$PWD; B=$(realpath "$1") MEDIA=$(realpath "$2") NODE=$(realpath "$3") FF=$(realpath "$4") LAB=$(realpath "$5"); BIN=$B
sed '/^case "\${1:-}" in/,$d' "$LAB" > /tmp/lablib.sh; source /tmp/lablib.sh; set +e +u; X=/tmp/hz-x
box() { # 名字 网络 ip 环境 前面的命令 主命令
  docker run -d --name $P-$1 --network $P-$2 --ip $3 --cap-add NET_ADMIN --shm-size 1g -e PATH=/ff:/node/bin:/usr/bin:/bin:/usr/sbin:/sbin $4 -v $B:/b:ro -v $MEDIA:/media:ro -v $NODE:/node:ro -v $FF:/ff:ro -v $R:/r:ro -v $X:/x hz-chrome sh -c "$5 exec $6" >/dev/null; }
RIG="node /r/scripts/share-rig/rig.mjs /b /media 8090 --stun 198.18.0.11:3478,198.18.0.12:3478"
one() { # 家里 看的人 [换到]
  local H=$1 D=$2 D2=$3; down; image; docker run --rm -v /tmp:/t hz-chrome rm -rf /t/hz-x; mkdir -p $X
  net wan 198.18.0.0/24 0; net lanh 10.99.1.0/24 1; net lanh0 10.99.3.0/24 3; net land 10.99.2.0/24 2
  run stun1 wan 198.18.0.11 -- "/bin/hz/hazel-nettest stun --dir /tmp/i"; run stun2 wan 198.18.0.12 -- "/bin/hz/hazel-nettest stun --dir /tmp/i"
  box sig wan 198.18.0.10 "-e ROLE=front -e X=/x" "" "$RIG"; local e="-e ROLE=home -e X=/x -e FRONT=198.18.0.10"
  case $H in open) box server wan 198.18.0.20 "$e" "" "$RIG";;
    easy|hard) router rh wan 198.18.0.2 lanh 10.99.1.2 $H; box server lanh 10.99.1.10 "$e" "ip route replace default via 10.99.1.2;" "$RIG";;
    easy2) router rh0 wan 198.18.0.2 lanh0 10.99.3.2 easy; router rh lanh0 10.99.3.3 lanh 10.99.1.2 easy 10.99.3.2; box server lanh 10.99.1.10 "$e" "ip route replace default via 10.99.1.2;" "$RIG";; esac
  local nw=wan ip=198.18.0.30 gw=""; [ $D = open ] || { router rd wan 198.18.0.3 land 10.99.2.2 $D; nw=land; ip=10.99.2.10; gw="ip route replace default via 10.99.2.2;"; [ -n "$D2" ] && router rd2 wan 198.18.0.4 land 10.99.2.3 $D2; }
  box device $nw $ip "${D2:+-e SWITCH=1}" "$gw" "google-chrome --headless=new --no-sandbox --disable-gpu --user-data-dir=/tmp/u --remote-debugging-port=9300 --autoplay-policy=no-user-gesture-required --unsafely-treat-insecure-origin-as-secure=http://198.18.0.10:8090 about:blank"
  for i in $(seq 60); do [ -s $X/links ] && break; python3 -c "import time;time.sleep(.5)"; done; python3 -c "import time;time.sleep(2)"; printf '%-6s %-6s %-5s ' $H $D $D2
  [ -n "$D2" ] && { ( for k in 1 2; do while ! docker exec $P-device test -f /tmp/go$k 2>/dev/null; do python3 -c "import time;time.sleep(.05)"; docker inspect $P-device >/dev/null 2>&1 || exit; done
    if [ $k = 1 ]; then off=rd; gwn=10.99.2.3; else docker exec $P-rd iptables -D FORWARD -j DROP; off=rd2; gwn=10.99.2.2; fi # 原来的路由器不打招呼就没了，一秒后走另一台；第二次换回来
    docker exec $P-$off iptables -I FORWARD -j DROP; python3 -c "import time;time.sleep(1)"; docker exec $P-device ip route replace default via $gwn; done ) & }
  timeout 150 docker exec $P-device node /r/scripts/share-rig/nat.mjs
}
case "$6" in "") for H in open easy easy2 hard; do for D in open easy hard noudp; do one $H $D; done; done;; switch) one easy easy hard; one easy hard easy;; *) one $6 $7; docker logs $P-server 2>&1 | tail -5; docker exec $P-server sh -c 'tail -5 /tmp/hz-rig-*/log' | cut -c1-200;; esac; down
