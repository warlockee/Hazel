#!/bin/bash
# 打洞实验场：用容器搭出“家里的路由器 / 设备那边的路由器 / 公网”，在各种路由器类型组合下跑真实的连接流程。
# 在装了 Docker 的 Linux 机器上跑（我们用 w2080）。实验里的机器之间只经我们自己的“路由器”容器互通。
#
#   lab.sh <家里> <设备> [次数]
#     家里：easy | hard | easy2（两层路由）| hard2 | open（服务器直接在公网）
#     设备：easy | hard | noudp（封 UDP）| noudp-hard | open
#   lab.sh matrix          跑完整的组合表
#   V6=1 lab.sh hard hard  两边再各有一段 IPv6（只支持单层路由的组合）；V=1 打印每次的详细结果
#   lab.sh down            清理
#
# 需要 BIN 目录里有 hazel-nettest 和 hazel-broker（linux/amd64，静态链接）。
set -uo pipefail
BIN=${BIN:-$HOME/hazel-lab/bin}
P=hzlab
IMG=hzlab-img
STUN=198.18.0.11:3478,198.18.0.12:3478

d() { docker "$@"; }
down() {
  d ps -aq --filter "name=^$P-" | xargs -r docker rm -f >/dev/null 2>&1
  for n in wan lanh lanh0 land; do d network rm $P-$n >/dev/null 2>&1; done
  return 0
}
image() {
  d image inspect $IMG >/dev/null 2>&1 && return
  printf 'FROM alpine:3\nRUN apk add --no-cache iptables ip6tables iproute2 curl\n' | d build -q -t $IMG - >/dev/null 2>&1
}
# V6=1 时每个网络再给一段 IPv6（2001:db8:N::/64），路由器对 IPv6 只做防火墙（外面来的未请求连接不放行）、不做地址转换
net() {
  local v6=(); [ "${V6:-}" = 1 ] && v6=(--ipv6 --subnet "2001:db8:$3::/64")
  d network create -d macvlan --internal --subnet "$2" "${v6[@]}" $P-$1 >/dev/null
}
# ip6 网络号 主机号 → --ip6 参数（V6=1 时）
ip6() { [ "${V6:-}" = 1 ] && echo "--ip6 2001:db8:$1::a$2"; }
# run 名字 网络 IP [docker 参数...] -- 命令
run() {
  local name=$1 net=$2 ip=$3; shift 3
  local extra=()
  while [ "$1" != "--" ]; do extra+=("$1"); shift; done; shift
  d run -d --name $P-$name --network $P-$net --ip $ip --cap-add NET_ADMIN --sysctl net.ipv6.conf.all.disable_ipv6=0 -v "$BIN":/bin/hz:ro "${extra[@]}" $IMG sh -c "$*" >/dev/null
}
# router 名字 外侧网络 外侧IP 内侧网络 内侧IP 模式 [外侧的下一跳]
router() {
  local name=$1 wnet=$2 wip=$3 lnet=$4 lip=$5 mode=$6 gw=${7:-}
  local w6="" l6=""
  if [ "${V6:-}" = 1 ]; then w6="--ip6 2001:db8:${R6W}::a${wip##*.}"; l6="--ip6 2001:db8:${R6L}::a${lip##*.}"; fi
  d run -d --name $P-$name --network $P-$wnet --ip $wip $w6 --cap-add NET_ADMIN --sysctl net.ipv4.ip_forward=1 --sysctl net.ipv6.conf.all.disable_ipv6=0 --sysctl net.ipv6.conf.all.forwarding=1 $IMG sleep infinity >/dev/null
  d network connect --ip $lip $l6 $P-$lnet $P-$name
  local rnd=""; case $mode in hard*|noudp-hard) rnd="--random-fully";; esac
  d exec $P-$name sh -c "
    W=\$(ip -o -4 addr | grep ' $wip/' | awk '{print \$2}')
    iptables -t nat -A POSTROUTING -o \$W -j MASQUERADE $rnd
    iptables -A INPUT -i \$W -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
    iptables -A INPUT -i \$W -j DROP   # 和真实的家用路由器一样：外面来的未请求包直接丢，不留痕迹
    iptables -P FORWARD DROP
    iptables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
    iptables -A FORWARD ! -i \$W -j ACCEPT
    case $mode in noudp*) iptables -I FORWARD -p udp -j DROP;; esac
    [ -n '$gw' ] && ip route replace default via $gw
    if [ '${V6:-}' = 1 ]; then
      ip6tables -P FORWARD DROP
      ip6tables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
      ip6tables -A FORWARD ! -i \$W -j ACCEPT
      case $mode in noudp*) ip6tables -I FORWARD -p udp -j DROP;; esac
    fi
    true"
}
via() { d exec $P-$1 ip route replace default via $2; }

up() {
  local H=$1 D=$2
  down; image
  net wan 198.18.0.0/24 0; net lanh 10.99.1.0/24 1; net lanh0 10.99.3.0/24 3; net land 10.99.2.0/24 2
  run broker wan 198.18.0.10 -- "/bin/hz/hazel-broker --dir /tmp/b --listen :443"
  run stun1 wan 198.18.0.11 -- "/bin/hz/hazel-nettest stun --dir /tmp/i"
  run stun2 wan 198.18.0.12 -- "/bin/hz/hazel-nettest stun --dir /tmp/i"
  sleep 1
  BFP=$(d exec $P-broker /bin/hz/hazel-nettest id --dir /tmp/b)
  local srv="mkdir -p /www && head -c 20000000 /dev/urandom > /www/big.bin && echo hi > /www/index.html && exec /bin/hz/hazel-nettest serve --dir /tmp/s --listen :17681 --tcp :17681 --upstream dir:/www --allow any --stun $STUN --broker 198.18.0.10:443 --broker-fp $BFP"
  case $H in
    open) run server wan 198.18.0.20 -- "$srv" ;;
    easy|hard)
      R6W=0 R6L=1 router rh wan 198.18.0.2 lanh 10.99.1.2 $H
      run server lanh 10.99.1.10 $(ip6 1 10) -- "ip route replace default via 10.99.1.2; ${V6:+ip -6 route replace default via 2001:db8:1::a2;} $srv" ;;
    easy2|hard2) # 两层：外层永远是 easy（运营商设备），内层按模式
      router rh0 wan 198.18.0.2 lanh0 10.99.3.2 easy
      router rh lanh0 10.99.3.3 lanh 10.99.1.2 ${H%2} 10.99.3.2
      run server lanh 10.99.1.10 -- "ip route replace default via 10.99.1.2; $srv" ;;
  esac
  case $D in
    open) run device wan 198.18.0.30 -- "sleep infinity" ;;
    *) R6W=0 R6L=2 router rd wan 198.18.0.3 land 10.99.2.2 $D
       run device land 10.99.2.10 $(ip6 2 10) -- "ip route replace default via 10.99.2.2; ${V6:+ip -6 route replace default via 2001:db8:2::a2;} sleep infinity" ;;
  esac
  if [ "${V6:-}" = 1 ]; then # 两个路由器互相知道对方后面的那段 IPv6
    d exec $P-rh ip -6 route replace 2001:db8:2::/64 via 2001:db8:0::a3 2>/dev/null
    d exec $P-rd ip -6 route replace 2001:db8:1::/64 via 2001:db8:0::a2 2>/dev/null
  fi
  sleep 3
  SFP=$(d exec $P-server /bin/hz/hazel-nettest id --dir /tmp/s)
}

one() {
  local H=$1 D=$2 N=${3:-3} ok=0 line=""
  up $H $D
  for i in $(seq $N); do
    line=$(d exec $P-device sh -c "rm -rf /tmp/d; timeout 25 /bin/hz/hazel-nettest tunnel --dir /tmp/d --fp $SFP --broker 198.18.0.10:443 --broker-fp $BFP --stun $STUN --once 2>&1 | grep 通道")
    echo "$line" | grep -q "已连接=true" && ok=$((ok+1))
    [ "${V:-}" = 1 ] && echo "    $line"
  done
  printf '%-7s %-11s %d/%d  %s\n' "$H" "$D" $ok $N "$(echo "$line" | sed -E 's/^.*通道：//; s/候选=[0-9]+ //')"
  [ "${V:-}" = 1 ] && d logs $P-server 2>&1 | grep -v "receive buffer" | tail -6 | sed 's/^/    [srv] /'
  [ "${KEEP:-}" = 1 ] || down
}

case "${1:-}" in
  down) down ;;
  matrix)
    for H in open easy easy2 hard hard2; do for D in open easy hard noudp noudp-hard; do one $H $D ${2:-3}; done; done ;;
  *) one "$1" "$2" "${3:-3}" ;;
esac
