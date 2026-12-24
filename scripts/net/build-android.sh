#!/bin/bash
# 把网络核心（/net）编成安卓原生库，放进 App 的 jniLibs（该目录不进 git，和 libmpv.so 一样）。
# 按 16 KB 内存页对齐（Google Play 对新系统的要求；4 KB 的机器照样能用）。
# 用法：scripts/net/build-android.sh        需要 Go（~/.local/opt/go）和 NDK（scripts/android/env.sh）
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$HOME/.local/opt/go/bin:$PATH"
source ~/.hazel-env 2>/dev/null || true
source scripts/android/env.sh
TC="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$(uname -s | tr A-Z a-z)-x86_64/bin"
OUT=flutter_proto/android/app/src/main/jniLibs
for a in "arm64 aarch64-linux-android24-clang arm64-v8a" "amd64 x86_64-linux-android24-clang x86_64" "arm armv7a-linux-androideabi24-clang armeabi-v7a"; do
  set -- $a
  mkdir -p "$OUT/$3"
  (cd net && CGO_ENABLED=1 GOOS=android GOARCH=$1 GOARM=7 CC="$TC/$2" \
    go build -tags app -buildmode=c-shared -trimpath -ldflags="-s -w -extldflags=-Wl,-z,max-page-size=16384" -o "../$OUT/$3/libhazelnet.so" ./mobile)
  rm -f "$OUT/$3/libhazelnet.h"
  ls -la "$OUT/$3/libhazelnet.so" | awk '{printf "%s %.1f MB\n", $9, $5/1048576}'
done
