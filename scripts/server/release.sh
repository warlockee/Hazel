#!/bin/bash
# 发 Hazel 服务器的免 Docker 包：打包 → 传到下载站 → 更新 server.json（install.sh 和下载页看它）。
#   scripts/server/release.sh [目标…]     默认 linux-x64 linux-arm64 win-x64；清单里别的目标的条目原样留着
# 在 alien-hub 上跑（下载站就在本机 /data/hazel-web）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; REL=/data/hazel-web/releases
V=$(sed -n 's/^version: *\([0-9.]*\)+.*/\1/p' "$ROOT/flutter_proto/pubspec.yaml")
[ $# -gt 0 ] || set -- linux-x64 linux-arm64 win-x64
"$ROOT/scripts/server/package.sh" "$@"
for T in "$@"; do
  ext=tar.gz; [ "${T%-*}" = win ] && ext=zip
  cp "$ROOT/release-out/server/hazel-server-$V-$T.$ext" "$REL/"
done
python3 - "$REL" "$V" "$@" <<'PY'
import hashlib, json, os, sys
rel, v, targets = sys.argv[1], sys.argv[2], sys.argv[3:]
mf = os.path.join(rel, "server.json")
m = json.load(open(mf)) if os.path.exists(mf) else {}
files = m.get("files", {})
for t in targets:
    name = f"hazel-server-{v}-{t}." + ("zip" if t.startswith("win") else "tar.gz")
    p = os.path.join(rel, name)
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""): h.update(b)
    files[t] = {"url": f"releases/{name}", "sha256": h.hexdigest(), "size": os.path.getsize(p), "version": v}
out = {"version": v, "files": files}
json.dump(out, open(mf + ".tmp", "w"), indent=2); os.replace(mf + ".tmp", mf)
keep = {os.path.basename(x["url"]) for x in files.values()}
for n in os.listdir(rel):
    if n.startswith("hazel-server-") and n not in keep: os.remove(os.path.join(rel, n)); print("清理旧包：", n)
print(json.dumps({k: x["version"] for k, x in files.items()}))
PY
rm -f "$ROOT"/release-out/server/hazel-server-*
