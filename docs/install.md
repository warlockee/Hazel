# 安装 Hazel 服务器

给它一个放影片的文件夹（电脑硬盘、移动硬盘、NAS 上的共享目录都行），它就是你的私人片库。装好以后用手机扫码连上；
连上的设备出门在外也能直接连回来，不用设置路由器、不用域名，影片不经过任何中转。

下载页：<https://get.hazel.direct/server>

## Windows / Mac：安装程序

- **Windows 10 / 11（64 位）**：下载 `HazelServer-x.y.z-setup.exe`，双击安装，选好影片文件夹。装完自动启动并打开设置页，以后开机（登录后）自动运行。
  安装程序会给 Windows 防火墙加放行规则。还没有微软认可的签名，第一次运行提示「Windows 已保护你的电脑」时点「更多信息 → 仍要运行」。
- **Mac（macOS 11 及以上，Apple 芯片和 Intel 都行）**：下载 `HazelServer-x.y.z.dmg`，把 Hazel Server 拖进「应用程序」再打开，选好影片文件夹。
  以后登录时自动运行。第一次读移动硬盘 / 网络盘、第一次让路由器开端口时，系统会各问一次是否允许，点允许。

两边都一样：**再打开一次 Hazel Server**（开始菜单 / 应用程序）会出一个小菜单——打开设置页、换影片文件夹、停止服务器、停止并取消开机启动。
设置和数据在 `%LOCALAPPDATA%\HazelServer`（Windows）/ `~/Library/Application Support/HazelServer`（Mac），里面的 `server.log` 是日志。
移动硬盘或网络盘开机时挂得慢没关系，服务器会等文件夹出现再启动。

## Linux：一条命令（不用 Docker）

    curl -fsSL https://get.hazel.direct/install.sh | sh -s -- /放影片的文件夹

x64 和 arm64（树莓派 4 / 5 等）的 glibc 系统。自带运行环境（Node、ffmpeg），装成一个 systemd 服务，开机自启：

- 用 root / sudo 跑：装到 `/opt/hazel-server`，数据在 `/var/lib/hazel-server`；
- 普通用户跑：装到 `~/.local/share/hazel-server`（用户级服务，并打开「不登录也运行」）。

再跑一次就是升级（设置保留）；换影片文件夹就把新路径写在最后再跑一次；`… | sh -s -- --uninstall` 卸载；`--port 8080` 换端口。
日志：`journalctl -u hazel-server`（普通用户装的加 `--user`）。Alpine 这类 musl 系统请用下面的 Docker。

## 装好以后（三种装法都一样）

1. 设置页 `http://<这台机器的局域网 IP>:17680/setup` 上有一个二维码（Windows / Mac 会自动打开这一页）。
2. 用手机相机扫它，按提示装 App，装好就连上了。第一台设备是管理员，连上后这一页关闭。
3. 以后在 App「我的 → 设备管理」里邀请其它设备（二维码或邀请链接）。
4. 设置页底部和 App 的「设备管理」里会写着远程访问的状态。绝大多数家庭网络开箱即用；提示「路由器每次连接都换端口」时，
   把服务器接到主路由器下、在路由器上打开 UPnP，或者把端口 17681（UDP 和 TCP）转发给这台机器。

## Docker

服务器也有 Docker 镜像：`ghcr.io/warlockee/hazel-server`（x86 和 ARM 都有），NAS 上一般用它。

### 一条命令

把 `/path/to/media` 换成放影片的文件夹：

    docker run -d --name hazel --restart unless-stopped \
      -p 17680:8080 -p 17681:17681/udp -p 17681:17681/tcp \
      -v /path/to/media:/media:ro \
      -v hazel_data:/data \
      ghcr.io/warlockee/hazel-server:latest

然后：

1. 用浏览器打开 `http://<这台机器的局域网 IP>:17680/setup`。
2. 用手机相机扫页面上的二维码，按提示装 App，装好就连上了。第一台设备是管理员，扫完这个页面就关闭。
3. 以后在 App「我的 → 设备管理」里邀请其它设备（二维码或邀请链接）。

影片按文件夹自动分类：顶层文件夹名是分类，文件名是标题。

### Docker Compose

下载 [`deploy/compose.yml`](../deploy/compose.yml)，把里面的 `/path/to/media` 改成影片文件夹，然后 `docker compose up -d`。

### 群晖（DSM 7.2 及以上，Container Manager）

1. File Station 里建一个文件夹 `docker/hazel`，把 [`deploy/compose.yml`](../deploy/compose.yml) 传进去。
2. Container Manager →「项目」→「新增」：路径选 `docker/hazel`，来源选「使用现有的 docker-compose.yml」。
3. 在编辑框里把 `/path/to/media` 改成影片的实际路径，比如 `/volume1/video`。
4. 一路「下一步」→「完成」，等它拉取镜像并启动。
5. 浏览器打开 `http://<群晖 IP>:17680/setup`。

### 飞牛（fnOS）

1. 「Docker」→「Compose」→「新增项目」，项目名填 `hazel`，路径随意（比如 `/vol1/1000/docker/hazel`）。
2. 选「创建 docker-compose.yml」，把 [`deploy/compose.yml`](../deploy/compose.yml) 的内容贴进去，`/path/to/media` 改成影片的实际路径，比如 `/vol1/1000/video`。
3. 勾选「创建后立即启动」，确定。
4. 浏览器打开 `http://<飞牛 IP>:17680/setup`。

### Unraid

1. 把模板下载到 U 盘的模板目录：

       wget -O /boot/config/plugins/dockerMan/templates-user/my-hazel.xml \
         https://raw.githubusercontent.com/warlockee/Hazel/main/deploy/unraid/hazel.xml

2. 「Docker」→「Add Container」→ Template 选 `hazel`。
3. 「影片文件夹」改成你的共享，比如 `/mnt/user/media`，点「Apply」。
4. 在容器图标上点「WebUI」，或打开 `http://<Unraid IP>:17680/setup`。

## 常见问题

- **片库是空的 / 读不到影片**：服务默认以用户 1000:1000 的身份读文件。在 NAS 上用 `id <你的用户名>` 查到 UID 和 GID，设环境变量 `PUID`、`PGID`（compose 里已留好位置；Unraid 模板默认 99:100）。
- **App 里的「服务器地址」填什么**：用浏览器打开 `http://<这台机器的局域网 IP>:17680`，页面上会写明服务器地址，照着填。启动日志里也会打印（`docker logs hazel`）。
- **忘了管理员连接码**：`docker exec hazel node codes.mjs show 管理员`。
- **从外网访问**：不用做任何设置。服务器自带远程访问：设备在家里连上过一次（或者用带二维码的邀请加进来），出门后 App 会自己直接连回这台服务器——不用开路由器端口，不用 VPN，影片数据只在你的设备和服务器之间传，不经过任何第三方服务器。端口 17681（UDP 和 TCP）就是它用的；启动日志里有一行 `[net] 远程访问已启用`。设置页「服务器」那一行会写明当前走的是哪条路。不想要就设环境变量 `HAZEL_REMOTE=off`。
- **出门后连不回来 / App「设备管理」里远程访问是黄色提示**：换用主机网络版 [`deploy/compose.host.yml`](../deploy/compose.host.yml)（仅 Linux）。容器直接用这台机器的网络后，远程访问能用 IPv6、能请路由器自动开入口（UPnP / NAT-PMP），连通的机会大得多。数据卷不变，换文件后 `docker compose -f compose.host.yml up -d` 即可。
- **想要一个能在浏览器里打开的外网地址**：见 `deploy/compose.yml` 里 cloudflared 那一段。有了外网地址后设 `HAZEL_PUBLIC_URL`，邀请链接会用它；App 直连打不通的时候也会走它。
- **占多少空间**：转码缓存默认最多 20GB，超过后自动清最久没看的；用环境变量 `CACHE_MAX_GB` 调整。设备清单和密钥都在 `/data`，备份这一个目录就够。
- **更新**：`docker pull ghcr.io/warlockee/hazel-server:latest` 后重建容器（compose：`docker compose pull && docker compose up -d`）。数据在 `/data`，不会丢。
- **影片在另一台 NAS 的 SMB 共享里**：先在宿主机上把共享挂载成本地目录，再把这个目录映射到 `/media`。
