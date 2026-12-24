#!/bin/sh
# 打印编进 hazel-net 的每个 Go 模块的许可全文。在 net/cmd/hazel-net 目录里、用编它的那套 Go 跑。
echo "──────── hazel-net: Go standard library ────────"; cat "$(go env GOROOT)/LICENSE"
go list -deps -f '{{with .Module}}{{if not .Main}}{{.Path}} {{.Version}} {{.Dir}}{{end}}{{end}}' . | sort -u | while read -r path ver dir; do
  case "$path" in hazel.direct/*|"") continue;; esac
  echo; echo "──────── hazel-net: $path $ver ────────"
  found=; for f in "$dir"/LICENSE* "$dir"/COPYING* "$dir"/NOTICE*; do [ -f "$f" ] && { cat "$f"; found=1; }; done
  [ -n "$found" ] || { echo "没有找到 $path 的许可文件" >&2; exit 1; }
done
echo; echo "──────── hazel-net: BBR congestion control, from github.com/apernet/hysteria v2.14.1 ────────"; cat ../../core/bbr/LICENSE
