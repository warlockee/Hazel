#!/bin/bash
# 把一份样片目录按文件拆成几份同时测（每份一个文件、各用各的容器和缓存），用满多核机器。
#   shards.sh <工作目录> <输出文件名> [run.py 的其它参数…]      结果合并到 <工作目录>/<输出文件名>
# 只适合不抢 CPU 的方式（直接播文件、备片后）；「第一次播」要现场转码，请单独串行跑。
set -euo pipefail
W=$(realpath "$1"); OUT=$2; shift 2
HERE=$(dirname "$(realpath "$0")")
i=0; pids=()
for f in "$W"/lib/bench/*; do
  n=$(basename "$f"); [ "$n" = master.mkv ] && continue
  i=$((i + 1)); d="$W/shard-$i"; mkdir -p "$d/lib/bench"; ln -f "$f" "$d/lib/bench/$n"
  python3 "$HERE/run.py" --work "$d" --tag "s$i" --out "$OUT" "$@" > "$d/run.log" 2>&1 &
  pids+=($!)
done
fail=0; for p in "${pids[@]}"; do wait "$p" || fail=1; done
python3 - "$W" "$OUT" <<'P'
import glob, json, sys
out = {}
for f in sorted(glob.glob(f"{sys.argv[1]}/shard-*/{sys.argv[2]}")): out.update(json.load(open(f)))
json.dump(out, open(f"{sys.argv[1]}/{sys.argv[2]}", "w"), indent=1, ensure_ascii=False)
print(len(out), "cells")
P
exit $fail
