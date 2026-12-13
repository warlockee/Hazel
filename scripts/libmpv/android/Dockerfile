# 编安卓播放内核（libmpv）用的工具环境，见 build.sh
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends build-essential git wget ca-certificates unzip zip \
    autoconf automake libtool pkg-config ninja-build nasm meson cmake gettext autopoint gperf \
    python3 python3-jinja2 python3-mako python3-jsonschema && rm -rf /var/lib/apt/lists/*
