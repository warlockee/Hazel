#!/bin/bash
# 把一份样片目录按文件拆成几份同时测（每份一个文件、各用各的容器和缓存），用满多核机器。
#   shards.sh <工作目录> <输出文件名> [run.py 的其它参数…]      结果合并到 <工作目录>/<输出文件名>
#   PAR=3 shards.sh …    同时最多跑几份（默认全部一起）。局域网那一档不限速，几十毫秒的数字全看 CPU 抢不抢得到：
#                        十份一起跑会互相拖慢（实测跳转从 35ms 涨到 60–100ms），要干净的数字就少开几份
# 只适合不抢 CPU 的方式（直接播文件、备片后）；「第一次播」要现场转码，请单独串行跑。
set -euo pipefail
W=$(realpath "$1"); OUT=$2; shift 2
HERE=$(dirname "$(realpath "$0")")
PAR=${PAR:-100}
i=0; dirs=()
for f in "$W"/lib/bench/*; do
  n=$(basename "$f"); [ "$n" = master.mkv ] && continue
  i=$((i + 1)); d="$W/shard-$i"; mkdir -p "$d/lib/bench"; ln -f "$f" "$d/lib/bench/$n"; rm -f "$d/exit"
  while [ "$(jobs -rp | wc -l)" -ge "$PAR" ]; do wait -n || true; done
  ( python3 "$HERE/run.py" --work "$d" --tag "s$i" --out "$OUT" "$@" > "$d/run.log" 2>&1; echo $? > "$d/exit" ) &
  dirs+=("$d")
done
wait || true
fail=0; for d in "${dirs[@]}"; do [ "$(cat "$d/exit" 2>/dev/null)" = 0 ] || fail=1; done
python3 - "$W" "$OUT" <<'P'
import glob, json, sys
out = {}
for f in sorted(glob.glob(f"{sys.argv[1]}/shard-*/{sys.argv[2]}")): out.update(json.load(open(f)))
json.dump(out, open(f"{sys.argv[1]}/{sys.argv[2]}", "w"), indent=1, ensure_ascii=False)
print(len(out), "cells")
P
exit $fail
