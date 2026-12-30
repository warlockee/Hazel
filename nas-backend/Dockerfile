# 榛子 Hazel 服务器（仅播放服务：目录扫描、封面、直连 / HLS、读取同目录 .srt）。
# 字幕「生成」依赖 whisper / Python / 本地大模型，不在镜像里；已有的 .srt 照常读取。
# 构建上下文是仓库根目录：docker build -f nas-backend/Dockerfile .

# 远程访问组件（Go，源码在 /net）：在构建机的原生架构上交叉编译，不走模拟
FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS net
ARG TARGETOS=linux
ARG TARGETARCH
WORKDIR /src
COPY net/go.mod net/go.sum ./
COPY net/cmd/hazel-net/go.mod net/cmd/hazel-net/go.sum ./cmd/hazel-net/
COPY net/third_party/ ./third_party/
RUN cd cmd/hazel-net && go mod download
COPY net/ ./
RUN cd cmd/hazel-net && CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -trimpath -ldflags="-s -w" -o /hazel-net . && sh ../../licenses.sh > /hazel-net-LICENSES.txt

FROM node:22-alpine
LABEL org.opencontainers.image.source=https://github.com/warlockee/Hazel \
      org.opencontainers.image.title="Hazel server" \
      org.opencontainers.image.description="榛子 Hazel 服务器：自带服务器的私人媒体库"
RUN apk add --no-cache ffmpeg tini su-exec
WORKDIR /app
# /data 归 node 用户（uid 1000）：命名卷首次创建时继承这里的属主，容器里不用 root 也能写
RUN mkdir -p /data && chown node:node /data
COPY nas-backend/server.mjs nas-backend/faststart.mjs nas-backend/vmkv.mjs nas-backend/weave.mjs nas-backend/qr.mjs nas-backend/subtitles.mjs nas-backend/codes.mjs nas-backend/codes-lib.mjs nas-backend/i18n.mjs nas-backend/net.mjs nas-backend/shares.mjs nas-backend/setup-page.mjs nas-backend/translate-llm.mjs nas-backend/translate.py nas-backend/docker-entrypoint.sh ./
COPY nas-backend/page ./page
COPY --from=net /hazel-net /hazel-net-LICENSES.txt ./
# /media：影片（只读，由 compose 直接挂载 NAS 的 SMB 共享）；/data：缓存、设备连接码清单、会话签名密钥（只需要持久化这一个目录）
ENV MEDIA_DIR=/media DATA_DIR=/data PORT=8080 NODE_ENV=production
VOLUME /data
# 8080：服务本身；17681（UDP + TCP）：远程直连，设备从外网直接连进来用的（HAZEL_NET_PORT 可改，容器内外要用同一个端口号）
EXPOSE 8080 17681/udp 17681/tcp
HEALTHCHECK --interval=30s --timeout=5s --start-period=120s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:${PORT}/health || exit 1
# 不写 USER：入口脚本先把 /data 的属主改对，再降到 PUID:PGID（默认 1000，即 node 用户）
ENTRYPOINT ["/sbin/tini", "--", "/app/docker-entrypoint.sh"]
CMD ["node", "server.mjs"]
