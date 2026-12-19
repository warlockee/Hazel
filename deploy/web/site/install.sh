#!/bin/sh
# Hazel 服务器一键安装（Linux，不用 Docker）。
#
#   curl -fsSL https://get.hazel.direct/install.sh | sh -s -- /放影片的文件夹
#
# 装什么：一个自带运行环境的目录（Node、ffmpeg、远程直连组件），加一个开机自启的 systemd 服务。
#   用 root / sudo 跑：装到 /opt/hazel-server，数据在 /var/lib/hazel-server
#   普通用户跑：    装到 ~/.local/share/hazel-server，数据在它下面的 data/
# 再跑一次 = 升级（设置保留）。其它用法：
#   … | sh -s -- --uninstall          卸载（数据目录留着，要删自己删）
#   … | sh -s -- --port 8080 /影片     换端口（默认 17680）
set -eu
BASE="${HAZEL_BASE:-https://get.hazel.direct}"
PORT=""; MEDIA=""; UNINSTALL=""
while [ $# -gt 0 ]; do
  case "$1" in
    --uninstall) UNINSTALL=1 ;;
    --port) PORT="$2"; shift ;;
    -h|--help) sed -n '2,12p' "$0" 2>/dev/null || true; exit 0 ;;
    -*) echo "不认识的参数：$1 / unknown option: $1" >&2; exit 2 ;;
    *) MEDIA="$1" ;;
  esac
  shift
done
say() { printf '%s\n' "$*"; }
die() { printf '\n✗ %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Linux ] || die "这个脚本只管 Linux。macOS / Windows 请到 $BASE 下载安装程序。 (Linux only — get the macOS / Windows installer at $BASE)"
case "$(uname -m)" in x86_64|amd64) ARCH=x64 ;; aarch64|arm64) ARCH=arm64 ;; *) die "不支持的处理器：$(uname -m)。可以改用 Docker 版。(unsupported CPU; use the Docker image instead)" ;; esac
if ldd --version 2>&1 | grep -qi musl; then die "这个系统用的是 musl（比如 Alpine），请改用 Docker 版：$BASE (musl-based system: use the Docker image)"; fi

if [ "$(id -u)" = 0 ]; then
  DIR=/opt/hazel-server; DATA=/var/lib/hazel-server; UNIT=/etc/systemd/system/hazel-server.service; SC="systemctl"
  RUNAS="${SUDO_USER:-root}"
else
  DIR="$HOME/.local/share/hazel-server"; DATA="$DIR/data"; UNIT="$HOME/.config/systemd/user/hazel-server.service"; SC="systemctl --user"
  RUNAS=""
fi
HAVE_SD=""; if command -v systemctl >/dev/null 2>&1 && $SC show-environment >/dev/null 2>&1; then HAVE_SD=1; fi

if [ -n "$UNINSTALL" ]; then
  [ -n "$HAVE_SD" ] && { $SC disable --now hazel-server >/dev/null 2>&1 || true; }
  rm -f "$UNIT"; [ -n "$HAVE_SD" ] && $SC daemon-reload || true
  rm -rf "$DIR/app" "$DIR/node" "$DIR/ffmpeg" "$DIR/ffprobe" "$DIR/VERSION" "$DIR/LICENSES.txt" "$DIR/hazel-server" "$DIR/config.env"
  rmdir "$DIR" 2>/dev/null || true
  say "已卸载。数据（设备清单、缓存）还在 $DATA，不要了可以删掉。 / Uninstalled. Data is still in $DATA."
  exit 0
fi

# 影片文件夹：参数给了就用；升级时沿用原来的；都没有就问
OLD_MEDIA=""; OLD_PORT=""
if [ -f "$DIR/config.env" ]; then
  OLD_MEDIA=$(sed -n 's/^MEDIA_DIR=//p' "$DIR/config.env"); OLD_PORT=$(sed -n 's/^PORT=//p' "$DIR/config.env")
fi
[ -n "$MEDIA" ] || MEDIA="$OLD_MEDIA"
if [ -z "$MEDIA" ]; then
  [ -r /dev/tty ] || die "要告诉我影片放在哪个文件夹： … | sh -s -- /放影片的文件夹 (pass your media folder as an argument)"
  printf '影片放在哪个文件夹？ / Where are your videos? ' > /dev/tty; read -r MEDIA < /dev/tty
fi
[ -d "$MEDIA" ] || die "没有这个文件夹：$MEDIA (no such folder)"
MEDIA=$(cd "$MEDIA" && pwd)
PORT="${PORT:-${OLD_PORT:-17680}}"

fetch() { if command -v curl >/dev/null 2>&1; then curl -fL --retry 3 --progress-bar -o "$2" "$1"; else wget -q --show-progress -O "$2" "$1"; fi; }
fetchq() { if command -v curl >/dev/null 2>&1; then curl -fsSL "$1"; else wget -qO- "$1"; fi; }
command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || die "需要 curl 或 wget (need curl or wget)"
command -v sha256sum >/dev/null 2>&1 || die "需要 sha256sum"

say "→ 查最新版本 / checking the latest version"
MF=$(fetchq "$BASE/server.json") || die "连不上 $BASE"
field() { printf '%s' "$MF" | tr -d '\n' | sed -n "s/.*\"linux-$ARCH\"[^}]*\"$1\": *\"\{0,1\}\([^\",}]*\).*/\1/p"; }
VER=$(printf '%s' "$MF" | tr -d '\n' | sed -n 's/.*"version": *"\([^"]*\)".*/\1/p')
URL=$(field url); SUM=$(field sha256)
[ -n "$VER" ] && [ -n "$URL" ] && [ -n "$SUM" ] || die "版本清单看不懂 (bad manifest)"
case "$URL" in http*) ;; *) URL="$BASE/$URL" ;; esac

if [ -f "$DIR/VERSION" ] && [ "$(cat "$DIR/VERSION")" = "$VER" ] && [ "$MEDIA" = "$OLD_MEDIA" ] && [ "$PORT" = "$OLD_PORT" ]; then
  say "已经是最新的 $VER。 / Already up to date."
else
  if [ ! -f "$DIR/VERSION" ] || [ "$(cat "$DIR/VERSION")" != "$VER" ]; then
    TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
    say "→ 下载 Hazel 服务器 $VER（约 190 MB）/ downloading"
    fetch "$URL" "$TMP/pkg.tar.gz"
    [ "$(sha256sum "$TMP/pkg.tar.gz" | cut -d' ' -f1)" = "$SUM" ] || die "下载的文件校验不对，再试一次。(checksum mismatch)"
    tar -xzf "$TMP/pkg.tar.gz" -C "$TMP"
    mkdir -p "$DIR"
    [ -n "$HAVE_SD" ] && { $SC stop hazel-server >/dev/null 2>&1 || true; }
    rm -rf "$DIR/app" "$DIR/node" "$DIR/ffmpeg" "$DIR/ffprobe"
    mv "$TMP/hazel-server/"* "$DIR/"
  fi
  mkdir -p "$DATA"
  [ -z "$RUNAS" ] || [ "$RUNAS" = root ] || chown -R "$RUNAS" "$DATA"
  printf 'MEDIA_DIR=%s\nDATA_DIR=%s\nPORT=%s\nHAZEL_HOST_PORT=%s\nNODE_ENV=production\n' "$MEDIA" "$DATA" "$PORT" "$PORT" > "$DIR/config.env"
  cat > "$DIR/hazel-server" <<RUN
#!/bin/sh
# 启动 Hazel 服务器（设置在同目录的 config.env 里）
D=\$(cd "\$(dirname "\$0")" && pwd)
set -a; . "\$D/config.env"; set +a
PATH="\$D:\$PATH"; export PATH
exec "\$D/node" "\$D/app/server.mjs"
RUN
  chmod 755 "$DIR/hazel-server"
fi

if [ -n "$HAVE_SD" ]; then
  mkdir -p "$(dirname "$UNIT")"
  {
    printf '[Unit]\nDescription=Hazel server\nAfter=network-online.target\nWants=network-online.target\n\n[Service]\nExecStart=%s/hazel-server\nRestart=always\nRestartSec=3\n' "$DIR"
    [ -z "$RUNAS" ] || printf 'User=%s\n' "$RUNAS"
    if [ "$(id -u)" = 0 ]; then printf '\n[Install]\nWantedBy=multi-user.target\n'; else printf '\n[Install]\nWantedBy=default.target\n'; fi
  } > "$UNIT"
  $SC daemon-reload
  $SC enable hazel-server >/dev/null 2>&1 || true
  $SC restart hazel-server
  # 普通用户：让服务在没人登录时也跑着
  [ "$(id -u)" = 0 ] || loginctl enable-linger "$(id -un)" >/dev/null 2>&1 || LINGER_FAIL=1
else
  say "（这台机器没有 systemd：不会开机自启。现在先在后台跑起来。）"
  fetchq "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 || nohup "$DIR/hazel-server" > "$DATA/server.log" 2>&1 &
fi

i=0; OK=""
while [ $i -lt 40 ]; do
  if fetchq "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then OK=1; break; fi
  i=$((i + 1)); sleep 1
done
if [ -z "$OK" ]; then
  if [ -z "$HAVE_SD" ]; then LOGHINT="$DATA/server.log"; elif [ "$(id -u)" = 0 ]; then LOGHINT="journalctl -u hazel-server -n 50"; else LOGHINT="journalctl --user -u hazel-server -n 50"; fi
  die "服务没起来，看日志：$LOGHINT (the server did not start; see the log)"
fi

IP=$( (ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p') || true)
[ -n "$IP" ] || IP=$(hostname -I 2>/dev/null | awk '{print $1}')
[ -n "$IP" ] || IP="<这台机器的 IP>"
say ""
say "✓ Hazel 服务器 $VER 跑起来了，影片文件夹：$MEDIA"
say ""
say "  下一步：用同一个 Wi-Fi 下的手机或电脑的浏览器打开"
say "      http://$IP:$PORT/setup"
say "  用手机相机扫页面上的二维码，装好 App 就连上了。连上以后出门在外也能看。"
say ""
say "  Next: on a phone or computer on the same network open  http://$IP:$PORT/setup"
say "  and scan the QR code. Once connected, it also works away from home."
[ -z "${LINGER_FAIL:-}" ] || say "  （注意：没能设置成「不登录也运行」。想让它在你退出登录后继续跑：sudo loginctl enable-linger $(id -un)）"
