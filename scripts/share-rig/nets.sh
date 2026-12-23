#!/bin/bash
# 异地网络：家里和浏览器各在一个容器里，中间加延迟、限速、丢包。
#   nets.sh <放二进制的目录> <片子目录> <node 目录> <ffmpeg 目录>    镜像 hz-chrome：debian + google-chrome + iproute2
cd "$(dirname "$0")/../.."; R=$PWD; BIN=$(realpath "$1") MEDIA=$(realpath "$2") NODE=$(realpath "$3") FF=$(realpath "$4"); NET=${NET:-7}; I=172.31.$NET; H=hs$NET; J=/tmp/hs-rig-$NET.json   # NET 不同就能同时跑几份
docker rm -f $H-home $H-br $H-stun >/dev/null 2>&1; docker network rm $H >/dev/null 2>&1; docker network create --subnet $I.0/24 $H >/dev/null
docker run -d --name $H-stun --network $H --ip $I.5 -v $BIN:/b:ro hz-chrome /b/hazel-nettest stun --dir /tmp/i >/dev/null
docker run -d --name $H-home --network $H --ip $I.3 --cap-add NET_ADMIN -e PATH=/ff:/node/bin:/usr/bin:/bin:/usr/sbin:/sbin -v $BIN:/b:ro -v $MEDIA:/media:ro -v $NODE:/node:ro -v $FF:/ff:ro -v $R:/r:ro hz-chrome sh -c "node /r/scripts/share-rig/rig.mjs /b /media 8090 --stun $I.5:3478 > /tmp/rig.json" >/dev/null
docker run -d --name $H-br --network $H --ip $I.4 --cap-add NET_ADMIN --shm-size 1g hz-chrome sh -c "google-chrome --headless=new --no-sandbox --disable-gpu --user-data-dir=/tmp/u --remote-debugging-port=9300 --autoplay-policy=no-user-gesture-required --unsafely-treat-insecure-origin-as-secure=http://$I.3:8090 about:blank & exec perl -MIO::Socket::INET -e '\$s=IO::Socket::INET->new(LocalPort=>9301,Listen=>50,ReuseAddr=>1);\$SIG{CHLD}=\"IGNORE\";while(\$c=\$s->accept){next if fork;\$d=IO::Socket::INET->new(\"127.0.0.1:9300\");if(!fork){while(sysread(\$c,\$b,65536)){syswrite(\$d,\$b)}shutdown(\$d,1);exit}while(sysread(\$d,\$b,65536)){syswrite(\$c,\$b)}shutdown(\$c,1);exit}'" >/dev/null
for i in $(seq 60); do docker exec $H-home test -s /tmp/rig.json && break; python3 -c "import time;time.sleep(.5)"; done; docker exec $H-home cat /tmp/rig.json > $J
net() { # 名字 往返毫秒 Mbit 丢包%
  for c in $H-home $H-br; do docker exec $c tc qdisc del dev eth0 root 2>/dev/null; done; local l=""; [ "$4" = 0 ] || l="loss $4%"
  docker exec $H-home tc qdisc add dev eth0 root netem delay $(($2/2))ms rate $3mbit limit $(( $3*100*($2+150)/1200 + 60 )) $l; docker exec $H-br tc qdisc add dev eth0 root netem delay $(($2/2))ms limit 20000
  $NODE/bin/node scripts/share-rig/${T:-net}.mjs $J $I.4 9301 http://$I.3:8090 "$1" ${SECS:-30} 2>&1 | tail -4
}
if [ -n "$5" ]; then net "$5" $6 $7 $8; else net "同城 20ms 50M" 20 50 0; net "外网 60ms 20M" 60 20 0; net "跨洋 200ms 10M" 200 10 0; net "跨洋快 150ms 100M" 150 100 0; net "手机 80ms 30M 丢0.5%" 80 30 0.5; fi
docker logs $H-home 2>&1 | tail -3; docker rm -f $H-home $H-br $H-stun >/dev/null; docker network rm $H >/dev/null
