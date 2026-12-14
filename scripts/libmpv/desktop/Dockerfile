# Windows 版 libmpv 的交叉编译环境（mingw-w64）。用法见 windows.sh
FROM ubuntu:24.04
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      gcc g++ libc6-dev mingw-w64 g++-mingw-w64-x86-64-posix nasm meson ninja-build cmake pkgconf python3 python3-jinja2 python3-markupsafe git ca-certificates make p7zip-full \
    && rm -rf /var/lib/apt/lists/*
