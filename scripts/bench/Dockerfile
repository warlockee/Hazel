# 测速用的播放器环境：mpv（和 Hazel 同一个播放内核）、VLC（libvlc）、nginx（当「普通文件共享」和限速代理）、tc（模拟外网）
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends mpv vlc-bin vlc-plugin-base python3 python3-vlc nginx-light iproute2 ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /bench
