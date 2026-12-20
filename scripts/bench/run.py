#!/usr/bin/env python3
"""播放测速：首帧延迟和跳转延迟，各种格式 × 几种播放方式 × 两种网络。
用法： scripts/bench/run.py --work <工作目录> [--runs 3] [--old <旧版仓库目录>] [--only 关键字]
  工作目录里要有 lib/bench/（make-samples.sh 生成的样片）；结果写到 <工作目录>/results.json（每跑完一次就落盘，可以中断后接着跑）。
需要：docker（播放器镜像 hazel-bench：docker build -t hazel-bench scripts/bench；服务端镜像 hazel-server:latest：docker build -t hazel-server nas-backend）。

播放方式：
  vlc-file    VLC 直接播 HTTP 上的原文件（nginx 当普通文件共享）—— 市面上的做法；VLC 默认设置（跳转精确到帧）
  vlc-fast-file  同上，但打开 VLC 的「快速跳转」（--input-fast-seek，跳到关键帧，和 Hazel 的做法一样）
  hazel-file  Hazel 的播放内核（mpv，同样的设置）直接播原文件
  old-first   Hazel 内核 + 旧版服务端（--old 指的那份代码），第一次播这部片
  new-first   Hazel 内核 + 新版服务端，备片还没做完时第一次播（只测需要备片的格式）
  new-ready   Hazel 内核 + 新版服务端，备片已完成
  app-file    App 直接播一个陌生地址的原文件：mpv 前面有本机代理（下过的留着、认格式提前取末尾），连接没热过
  app-file-ff6  同上，但播放器按 FFmpeg 6 的行为（算时长固定读末尾 250KB；现在安卓包里的 libmpv 是这个版本）
  app         同 new-ready，但和 App 里一样，播放器前面有本机代理（和服务端的连接常热）
  app-pre     同 app，并且点播前已经把片头取回来了（App 里手指 / 鼠标落到片子上就开始取）
  hazel-file-precise / new-ready-precise  同 hazel-file / new-ready，但跳转精确到帧（mpv 的 hr-seek；默认那两组是跳到关键帧）
  mpv-file    原版 mpv（不带任何设置，--no-config）直接播原文件 —— 发烧友眼里的标杆；它默认按绝对位置跳转是精确到帧的
  mpv-fast-file  同上，但关掉精确跳转（--hr-seek=no，跳到关键帧，和 Hazel 的做法一样）
  替对手调参数的几组（懂行的人会这么调；装好就用的样子是上面那几组）：
  vlc-c<N>-file    VLC 快速跳转，网络缓冲从默认的 1000 毫秒缩到 N 毫秒（--network-caching=N），例如 vlc-c0-file / vlc-c100-file / vlc-c300-file
  mpv-lowlat-file  原版 mpv 用它自带的低延迟配置（--profile=low-latency），跳到关键帧
  （mpv 照 Hazel 的那套设置调 = 上面的 hazel-file）
  tun-file / app-tun / app-pre-tun  同 new-ready / app / app-pre，但走「远程直连」的隧道（和 App 里同一段代码：QUIC，打洞直连后的那条路；
              --nettest 给 hazel-nettest）：服务器那一半跑在代理容器里（延迟 / 限速加在它的网卡上），设备那一半跑在播放器容器里。
              这是新用户默认的出门在外的路径（没配域名时）；原来那几种是「自己配了域名 / 反向代理」走 HTTP 的路径。
  jf-direct   原版 mpv 播 Jellyfin 服务器给的原文件（它的桌面客户端就是 mpv 内核；客户端能直接放时走这条）
  jf-hls      原版 mpv 播 Jellyfin 现场转成的 HLS（它的网页 / 电视客户端放不了原文件时走这条；H.264 的片子它只换封装不重编码。
              量到的主要是服务器那头的耗时，浏览器里的播放器另有自己的缓冲策略）
网络：lan = 不限；wan = 往返延迟 60ms、下行 20Mbit、瓶颈处排队约 120ms；far = 往返 200ms、10Mbit（跨洋连回家）；
      fast = 往返 150ms、100Mbit（见 NETS；tc netem，加在容器网卡上）。
每次播放：打开 → 首帧 → 跳到 6:03 → 跳到 6:37 → 跳回 1:01（都是按绝对位置跳，和 App 一样；故意不落在 6 秒分段的边界上），量每一步「下命令到新画面出来」。
--resume 363：换成量续播——「下命令打开 → 上次看到的第 363 秒的画面出来」一个数（各家都用自带的「从某一秒开始放」；
  app-pre / app-pre-tun 连续播的落点一起提前取，和 App 里手指落到看过的片子上时一样）。"""
import argparse, json, os, re, shutil, signal, subprocess, sys, time, urllib.request

ap = argparse.ArgumentParser()
ap.add_argument("--work", required=True); ap.add_argument("--runs", type=int, default=3)
ap.add_argument("--old", default=""); ap.add_argument("--only", default="")
ap.add_argument("--proxy-cli", default="", help="App 的本机代理编出来的可执行文件（dart compile exe flutter_proto/tool/proxy_cli.dart），测 app / app-pre 要")
ap.add_argument("--nets", default="lan,wan"); ap.add_argument("--modes", default="vlc-file,vlc-fast-file,hazel-file,old-first,new-first,new-ready")
ap.add_argument("--seeks", default="363,397,61"); ap.add_argument("--out", default="results.json")
ap.add_argument("--tag", default="", help="容器 / 网络名字的后缀：几份测速同时跑（各用各的工作目录）时互不相干")
ap.add_argument("--nettest", default="", help="hazel-nettest 可执行文件（linux，静态链接；net/cmd/hazel-nettest）：测隧道那几种方式要")
ap.add_argument("--jellyfin", default="jellyfin/jellyfin:latest", help="测 jf-* 用的 Jellyfin 镜像")
ap.add_argument("--proxy-args", default="", help="额外传给 proxy_cli 的参数（空格分开），对比试验用，例如 --no-burst")
ap.add_argument("--wrap", type=int, default=0, help="样片是把一段 N 秒的片子接了好多遍接出来的长片：画面上的时间码每 N 秒重来一次（VLC 那边靠时间码认跳转到了没有）")
ap.add_argument("--resume", type=float, default=0, help="续播：不量首帧和跳转，只量「打开 → 上次看到的第几秒的画面出来」（结果里是 resume）")
ap.add_argument("--resume-mode", default="", help="mpv 系的怎么续播：start（默认，一打开就从那里放，App 也是这样）/ seek（先打开、出了首帧再跳过去，对比用）")
ap.add_argument("--hold", action="store_true", help="搭好环境（第一种网络）就停住，手工调试用；Ctrl-C 收摊")
A = ap.parse_args()
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WORK = os.path.abspath(A.work); LIB = os.path.join(WORK, "lib"); OUT = os.path.join(WORK, A.out)
PORTS = {"new-ready": 18112, "new-ready-precise": 18112, "app": 18112, "app-pre": 18112, "old-first": 18113, "new-first": 18114}
TUN_MODES = ("tun-file", "app-tun", "app-pre-tun"); JF_MODES = ("jf-direct", "jf-hls")
READY_MODES = ("new-ready", "new-ready-precise", "app", "app-pre", *TUN_MODES)   # 都播「备好片的新版服务端」
TUN = "http://127.0.0.1:18080"   # 播放器容器里隧道的本机入口
SEEKS = A.seeks
T = ("-" + A.tag) if A.tag else ""
NET, BACK, PROXY, PLAYER = "hazel-bench" + T, "hazel-bench-back" + T, "hazel-bench-proxy" + T, "hazel-bench-player" + T
JF = "hazel-bench-jf" + T

def sh(*a, check=True, **k): return subprocess.run(a, check=check, capture_output=True, text=True, **k)
def log(*a): print(time.strftime("%H:%M:%S"), *a, flush=True)

files = sorted(f for f in os.listdir(os.path.join(LIB, "bench")) if not f.startswith(".") and f != "master.mkv")
results = json.load(open(OUT)) if os.path.exists(OUT) else {}
def save(): json.dump(results, open(OUT + ".tmp", "w"), indent=1, ensure_ascii=False); os.replace(OUT + ".tmp", OUT)

# ── 服务端（跑在容器里，用线上同一个镜像；宿主机防火墙通常不让容器回连宿主机端口） ──
SRV_IMAGE = os.environ.get("HAZEL_BENCH_SERVER_IMAGE", "hazel-server:latest")
srv_name = lambda mode: "hazel-bench-srv-%d%s" % (PORTS[mode], T)
srv_ip = {}
PATHS = {}   # (方式, 文件) → 列表里直接给的播放地址（新版服务端对能给文件的片子才有）
def start_server(mode, clean):
    stop_server(mode)
    cache = os.path.join(WORK, "cache-" + ("new-ready" if mode.startswith("new-ready") else mode))
    # 「第一次播」只清掉这部片的 HLS；封面和探测结果留着——真实情况下它们早在扫库时就做好了，不该和第一次点播抢 CPU
    if clean: shutil.rmtree(os.path.join(cache, "hls"), ignore_errors=True)
    os.makedirs(cache, exist_ok=True)
    code = os.path.join(A.old if mode == "old-first" else ROOT, "nas-backend")
    sh("docker", "run", "-d", "--name", srv_name(mode), "--network", BACK, "--user", f"{os.getuid()}:{os.getgid()}",
       "-v", f"{code}:/code:ro", "-v", f"{LIB}:/media:ro", "-v", f"{cache}:/cache",
       "-e", "MEDIA_DIR=/media", "-e", "CACHE_DIR=/cache", "-e", "DATA_DIR=", "-e", "PORT=8080", "-e", "HAZEL_PREGEN=" + ("1" if mode.startswith("new-ready") else "0"),
       "-w", "/tmp", "--entrypoint", "node", SRV_IMAGE, "/code/server.mjs")
    srv_ip[mode] = sh("docker", "inspect", "-f", f'{{{{(index .NetworkSettings.Networks "{BACK}").IPAddress}}}}', srv_name(mode)).stdout.strip()
    for _ in range(300):
        try:
            if urllib.request.urlopen(f"http://{srv_ip[mode]}:8080/health", timeout=1).status == 200: return prime(PORTS[mode], "/health")
        except Exception: time.sleep(0.1)
    raise SystemExit(f"{mode} 服务端起不来：docker logs {srv_name(mode)}")
UPS = {}   # 前面那台 nginx 后面现在有哪些上游：端口 → 探一下用的路径
def prime(port, path):
    """前面那台 nginx 认上游的名字只认一次（见 docker_up）：上游起来 / 重起之后叫它重新认，并且先走一个请求把名字解析掉。
    不这样的话（以前是每秒重新解析一次）：解析那一下正好到的几个并发请求，会被 nginx 倒着放行（它的等待队列是后进先出），
    文件最开头那一块反而最后到——普通服务器不会这样，只坑并发取的方式（我们）；实测一半的播放首字节晚 75ms（跨洋那一档）"""
    UPS[port] = path
    sh("docker", "exec", PROXY, "nginx", "-s", "reload", check=False)   # 重新认：它记着的名字全忘掉，所以下面把现有的上游都走一遍
    time.sleep(0.3)
    for p, q in UPS.items():
        for _ in range(2):
            sh("docker", "exec", PROXY, "python3", "-c", f"import urllib.request; urllib.request.urlopen('http://127.0.0.1:{p}{q}', timeout=3)", check=False)
def stop_server(mode):
    sh("docker", "rm", "-f", srv_name(mode), check=False); UPS.pop(PORTS[mode], None)
def edge(mode, path):
    env = json.dumps({"method": "GET", "path": path}).encode()
    return json.load(urllib.request.urlopen(urllib.request.Request(f"http://{srv_ip[mode]}:8080/api/edge/request", env, {"content-type": "application/json"}), timeout=120))
def ids(mode):
    """文件名 → 影片 id（服务端要先扫完库、探测完）"""
    for _ in range(120):
        items = edge(mode, "/api/videos?page=1&size=100")["data"]["items"]
        m = {}
        for f in files:
            hit = [v for v in items if v["title"] == os.path.splitext(f)[0]]
            if hit: m[f] = hit[0]["id"]; PATHS[(mode, f)] = hit[0].get("play_path")
        if len(m) == len(files) or (mode == "old-first" and len(m) >= len(files) - 2):
            # 等后台的探测 / 封面做完（连续 3 秒没有 ffmpeg / ffprobe 在跑）
            quiet = 0
            while quiet < 6:
                quiet = 0 if sh("docker", "exec", srv_name(mode), "pgrep", "ff", check=False).stdout.strip() else quiet + 1
                time.sleep(0.5)
            return m
        time.sleep(1)
    raise SystemExit(f"{mode} 没扫出全部样片: {m}")

NT = ["-v", f"{os.path.abspath(A.nettest)}:/usr/local/bin/hazel-nettest:ro"] if A.nettest else []

# ── 隧道（远程直连）：和 App 用的是同一段代码 ──
def tunnel_up(net):
    """服务器那一半在代理容器里（上游 = 备好片的服务端），设备那一半在播放器容器里开本机入口。每换一种网络重连一次，记下建立连接用了多久"""
    for c in (PROXY, PLAYER): sh("docker", "exec", c, "pkill", "-f", "hazel-nettest", check=False)
    time.sleep(0.5)
    fp = sh("docker", "exec", PROXY, "hazel-nettest", "id", "--dir", "/tmp/hz-serve").stdout.strip()
    sh("docker", "exec", "-d", PROXY, "sh", "-c", f"exec hazel-nettest serve --dir /tmp/hz-serve --listen :17681 --tcp :17681 --upstream http://{srv_name('new-ready')}:8080 --allow any > /tmp/hz-serve.log 2>&1")
    ip = sh("docker", "inspect", "-f", f'{{{{(index .NetworkSettings.Networks "{NET}").IPAddress}}}}', PROXY).stdout.strip()
    time.sleep(1)
    sh("docker", "exec", "-d", PLAYER, "sh", "-c", f"rm -rf /tmp/hz-dev; exec hazel-nettest tunnel --dir /tmp/hz-dev --fp {fp} --hint {ip}:17681 --listen 127.0.0.1:18080 > /tmp/hz-tun.log 2>&1")
    for _ in range(100):
        if sh("docker", "exec", PLAYER, "curl", "-s", "-o", "/dev/null", "-w", "%{http_code}", "-m", "3", TUN + "/health", check=False).stdout.strip() == "200": break
        time.sleep(0.3)
    else: raise SystemExit("隧道没通：" + sh("docker", "exec", PLAYER, "cat", "/tmp/hz-tun.log", check=False).stdout[-400:])
    line = sh("docker", "exec", PLAYER, "sh", "-c", "grep 通道 /tmp/hz-tun.log | tail -1", check=False).stdout.strip()
    log("隧道", net, line[line.find("通道"):])
    results.setdefault("_tunnel", {})[net] = line[line.find("通道"):]; save()

# ── Jellyfin（对手）：全新装一个，建库、等扫完，拿到每部片的 id ──
jf = {}
def jf_api(path, method="GET", body=None):
    h = {"content-type": "application/json", "Authorization": 'MediaBrowser Client="bench", Device="bench", DeviceId="bench1", Version="1.0"' + (f', Token="{jf["token"]}"' if jf.get("token") else "")}
    data = json.dumps(body).encode() if body is not None else (b"" if method != "GET" else None)
    with urllib.request.urlopen(urllib.request.Request(f"http://{jf['ip']}:8096{path}", data, h, method=method), timeout=120) as r:
        d = r.read()
    return json.loads(d) if d else None
def start_jellyfin():
    sh("docker", "rm", "-f", JF, check=False)
    for d in ("jf-config", "jf-cache"): shutil.rmtree(os.path.join(WORK, d), ignore_errors=True); os.makedirs(os.path.join(WORK, d))
    sh("docker", "run", "-d", "--name", JF, "--network", BACK, "--user", f"{os.getuid()}:{os.getgid()}",
       "-v", f"{LIB}:/media:ro", "-v", f"{WORK}/jf-config:/config", "-v", f"{WORK}/jf-cache:/cache", A.jellyfin)
    jf["ip"] = sh("docker", "inspect", "-f", f'{{{{(index .NetworkSettings.Networks "{BACK}").IPAddress}}}}', JF).stdout.strip()
    for _ in range(300):
        try:
            jf_api("/Startup/Configuration"); break
        except Exception: time.sleep(0.5)
    else: raise SystemExit(f"Jellyfin 起不来：docker logs {JF}")
    jf_api("/Startup/Configuration", "POST", {"UICulture": "en-US", "MetadataCountryCode": "US", "PreferredMetadataLanguage": "en"})
    jf_api("/Startup/User")
    jf_api("/Startup/User", "POST", {"Name": "bench", "Password": "benchbench"})
    jf_api("/Startup/Complete", "POST")
    prime(8196, "/System/Info/Public")
    a = jf_api("/Users/AuthenticateByName", "POST", {"Username": "bench", "Pw": "benchbench"})
    jf["token"], jf["user"] = a["AccessToken"], a["User"]["Id"]
    jf["version"] = jf_api("/System/Info")["Version"]
    # 不抓资料、不抽章节图 / 进度条缩略图：这些后台活和点播抢 CPU，真实使用里它们早就做完了
    opts = {"PathInfos": [{"Path": "/media/bench"}], "Enabled": True, "EnableRealtimeMonitor": False, "EnableChapterImageExtraction": False, "ExtractChapterImagesDuringLibraryScan": False,
            "EnableTrickplayImageExtraction": False, "ExtractTrickplayImagesDuringLibraryScan": False, "SaveLocalMetadata": False, "EnableInternetProviders": False, "MetadataSavers": [], "TypeOptions": []}
    jf_api("/Library/VirtualFolders?name=Bench&collectionType=homevideos&refreshLibrary=true", "POST", {"LibraryOptions": opts})
    for _ in range(600):
        items = jf_api(f"/Items?userId={jf['user']}&Recursive=true&IncludeItemTypes=Video,Movie&Fields=Path,MediaSources").get("Items", [])
        m = {os.path.basename(i.get("Path", "")): i["Id"] for i in items if i.get("MediaSources")}
        busy = [t["Name"] for t in jf_api("/ScheduledTasks") if t.get("State") != "Idle"]
        if all(f in m for f in files) and not busy: break
        # 建库时顺带触发的那次扫描有时什么也没扫到（库刚建好、目录还没挂进去就扫完了）：闲下来还缺片就再扫一次
        if not busy and _ % 5 == 4: jf_api("/Library/Refresh", "POST")
        time.sleep(1)
    else: raise SystemExit(f"Jellyfin 没扫出全部样片：{sorted(m)}，在跑的任务 {busy}")
    jf["ids"] = m
    json.dump(jf, open(os.path.join(WORK, "jf.json"), "w"))   # 手工调试用（--hold）：这个测试实例的地址和口令
    log("Jellyfin", jf["version"], "就绪，", len(m), "部片")
    results.setdefault("_versions", {})["jellyfin"] = jf["version"]; save()
def jf_url(mode, f, session):
    i = jf["ids"][f]
    if mode == "jf-direct": return f"http://{PROXY}:8196/Videos/{i}/stream{os.path.splitext(f)[1]}?static=true&mediaSourceId={i}&ApiKey={jf["token"]}"
    return (f"http://{PROXY}:8196/Videos/{i}/master.m3u8?ApiKey={jf["token"]}&MediaSourceId={i}&DeviceId=bench1&PlaySessionId={session}"
            "&VideoCodec=h264&AudioCodec=aac&VideoBitrate=12000000&AudioBitrate=192000&MaxWidth=1920&TranscodingMaxAudioChannels=2"
            "&SegmentContainer=ts&MinSegments=1&BreakOnNonKeyFrames=true")

# ── 容器和网络 ──
def docker_up():
    docker_down()
    sh("docker", "network", "create", NET); sh("docker", "network", "create", BACK)
    conf = os.path.join(WORK, "nginx.conf")
    ups = "".join(f"""
  server {{ listen {p}; location / {{ set $up hazel-bench-srv-{p}{T}; proxy_pass http://$up:8080; proxy_set_header Host $http_host; proxy_http_version 1.1; proxy_set_header Connection ""; proxy_buffering off; proxy_read_timeout 300; }} }}""" for p in sorted(set(PORTS.values())))
    open(conf, "w").write(f"""worker_processes 1; pid /tmp/nginx.pid; error_log /dev/stderr warn;
events {{ worker_connections 256; }}
http {{ access_log off; sendfile on; default_type application/octet-stream; resolver 127.0.0.11 valid=86400s;
  server {{ listen 8101; root /srv/media; }}{ups}
  server {{ listen 8196; location / {{ set $up {JF}; proxy_pass http://$up:8096; proxy_set_header Host $http_host; proxy_http_version 1.1; proxy_set_header Connection ""; proxy_buffering off; proxy_read_timeout 300; }} }}
}}
""")
    # 代理有两块网卡：前面那块对着播放器（限速 / 延迟只加在这块上），后面那块对着服务端
    sh("docker", "run", "-d", "--name", PROXY, "--network", NET, "--cap-add", "NET_ADMIN",
       "-v", f"{LIB}:/srv/media:ro", "-v", f"{conf}:/etc/nginx/nginx.conf:ro", *NT, "hazel-bench", "nginx", "-g", "daemon off;")
    sh("docker", "network", "connect", BACK, PROXY)
    sh("docker", "run", "-d", "--name", PLAYER, "--network", NET, "--cap-add", "NET_ADMIN", "-v", f"{os.path.dirname(os.path.abspath(__file__))}:/bench:ro", *NT, *(["-v", f"{A.proxy_cli}:/usr/local/bin/proxy_cli:ro"] if A.proxy_cli else []), "hazel-bench", "sleep", "infinity")
def docker_down():
    for c in (PROXY, PLAYER, JF, *("hazel-bench-srv-%d%s" % (p, T) for p in set(PORTS.values()))): sh("docker", "rm", "-f", c, check=False)
    for n in (NET, BACK): sh("docker", "network", "rm", n, check=False)
def iface(container):
    """容器里接在测速网络上的那块网卡"""
    ip = sh("docker", "inspect", "-f", f'{{{{(index .NetworkSettings.Networks "{NET}").IPAddress}}}}', container).stdout.strip()
    for l in sh("docker", "exec", container, "ip", "-o", "-4", "addr").stdout.splitlines():
        if f" {ip}/" in l: return l.split()[1]
    raise SystemExit("找不到网卡")
# 模拟的网络：名字 → (单程延迟 ms, 下行 Mbit, 瓶颈处最多排多少个包)。lan 不在表里 = 不加任何限制
NETS = {
    "wan": (30, 20, 250),     # 往返 60ms、20Mbit：国内跨城的家庭宽带
    "far": (100, 10, 250),    # 往返 200ms、10Mbit：跨洋连回家
    "fast": (75, 100, 1000),  # 往返 150ms、100Mbit：跨洋、两头都是好宽带
}
def set_net(net):
    for c in (PROXY, PLAYER):
        dev = iface(c)
        sh("docker", "exec", c, "tc", "qdisc", "del", "dev", dev, "root", check=False)
        if net in NETS:   # 延迟两头各加一半；限速加在下行（代理 → 播放器）
            half, mbit, limit = NETS[net]
            extra = ["rate", f"{mbit}mbit"] if c == PROXY else []
            sh("docker", "exec", c, "tc", "qdisc", "add", "dev", dev, "root", "netem", "delay", f"{half}ms", *extra, "limit", str(limit))

def one(job):
    r = sh("docker", "exec", PLAYER, "python3", "/bench/player.py", json.dumps(job), check=False, timeout=400)
    line = next((l for l in r.stdout.splitlines() if l.startswith("RESULT ")), None)
    return json.loads(line[7:]) if line else {"error": ("播放器异常: " + (r.stdout + r.stderr)[-200:])}

def needs_prep(f):   # 新版服务端不给原文件的（要换容器 / 转码，后台备成一个 MP4）
    return os.path.splitext(f)[1] in (".ts", ".avi", ".mpg", ".wmv") or f.startswith(("av1", "vp9", "mpeg4", "mpeg2", "wmv"))

def wait_pregen():
    log("等新版服务端备片完成…")
    quiet = 0
    time.sleep(30)
    while quiet < 20:
        # 并行跑几路时（shards.sh）等所有路都备完：别人在转码时测出来的数会偏慢
        names = [n for n in sh("docker", "ps", "--format", "{{.Names}}", check=False).stdout.split() if n.startswith("hazel-bench-srv")]
        busy = any(sh("docker", "exec", n, "pgrep", "-x", "ffmpeg", check=False).stdout.strip() for n in names)
        quiet = 0 if busy else quiet + 1
        time.sleep(1)
    log("备片完成")

def main():
    if "old-first" in A.modes and not A.old: raise SystemExit("测旧版服务端要给 --old <旧版仓库目录>")
    modes = [m for m in A.modes.split(",") if m]
    docker_up()
    try:
        idmap = {}
        if any(m in modes for m in READY_MODES):
            start_server("new-ready", clean=False); ids("new-ready"); wait_pregen(); r = ids("new-ready")   # 备完再取一次：备好的片子列表里才带播放地址
            for m in READY_MODES: idmap[m] = r
        if any(m in modes for m in TUN_MODES) and not A.nettest: raise SystemExit("测隧道要给 --nettest <hazel-nettest>")
        if any(m in modes for m in JF_MODES): start_jellyfin()
        for m in ("old-first", "new-first"):
            if m in modes: start_server(m, clean=True); idmap[m] = ids(m); stop_server(m)
        for net in A.nets.split(","):
            set_net(net)
            if any(m in modes for m in TUN_MODES): tunnel_up(net)
            if A.hold:
                log("hold", net, idmap); signal.pause()
            for f in files:
                if A.only and A.only not in f: continue
                for mode in modes:
                    if mode == "new-first" and not needs_prep(f): continue
                    key = f"{net}|{f}|{mode}"
                    runs = results.setdefault(key, [])
                    while len(runs) < A.runs:
                        if mode == "vlc-file": job = {"player": "vlc", "url": f"http://{PROXY}:8101/bench/{f}"}
                        elif mode == "vlc-fast-file": job = {"player": "vlc-fast", "url": f"http://{PROXY}:8101/bench/{f}"}
                        elif re.fullmatch(r"vlc-c\d+-file", mode): job = {"player": "vlc-fast", "url": f"http://{PROXY}:8101/bench/{f}", "opts": [f"--network-caching={mode.split('-')[1][1:]}"]}
                        elif mode == "mpv-lowlat-file": job = {"player": "mpv-stock", "url": f"http://{PROXY}:8101/bench/{f}", "fastseek": True, "opts": ["--profile=low-latency"]}
                        elif mode in ("hazel-file", "hazel-file-precise"): job = {"player": "mpv", "url": f"http://{PROXY}:8101/bench/{f}"}
                        elif mode == "mpv-file": job = {"player": "mpv-stock", "url": f"http://{PROXY}:8101/bench/{f}"}
                        elif mode == "mpv-fast-file": job = {"player": "mpv-stock", "url": f"http://{PROXY}:8101/bench/{f}", "fastseek": True}
                        elif mode in JF_MODES:
                            session = "b%d" % int(time.time() * 1000)
                            job = {"player": "mpv-stock", "url": jf_url(mode, f, session)}   # Jellyfin 自己的桌面客户端也是 mpv 内核，没有我们的那些设置
                        elif mode in TUN_MODES:
                            direct = PATHS.get(("new-ready", f))
                            if not direct: runs.append({"error": "这部片还没备好"}); continue
                            job = {"player": "mpv", "url": TUN + direct}
                            if mode != "tun-file": job["proxy"] = "prefetch" if mode == "app-pre-tun" else "warm"
                        elif mode == "app-file": job = {"player": "mpv", "url": f"http://{PROXY}:8101/bench/{f}", "proxy": "cold"}
                        elif mode == "app-file-ff6": job = {"player": "mpv", "url": f"http://{PROXY}:8101/bench/{f}", "proxy": "cold", "ff6": True}
                        else:
                            if f not in idmap[mode]: runs.append({"error": "服务端不认这种文件"}); continue
                            if mode in ("old-first", "new-first"):
                                # 另一个「第一次播」的服务端可能还在替上一次播放往前转码，先停掉，免得抢 CPU
                                stop_server("new-first" if mode == "old-first" else "old-first")
                                start_server(mode, clean=True); ids(mode)   # 「第一次播」：每次都从空缓存开始
                            raw = "" if mode == "old-first" else "&raw=1"
                            direct = PATHS.get(("new-ready" if mode.startswith(("new-ready", "app")) else mode, f)) if mode != "old-first" else None
                            # 和 App 一样：列表里带了播放地址的直接播，不再问服务端
                            if direct: job = {"player": "mpv", "url": f"http://{PROXY}:{PORTS[mode]}{direct}"}
                            else: job = {"player": "mpv", "api": {"endpoint": f"http://{PROXY}:{PORTS[mode]}", "path": f"/api/videos/{idmap[mode][f]}/play?ep=1&page_texts=0{raw}"}}
                        job["seeks"] = SEEKS
                        if A.resume: job["resume"] = A.resume
                        if A.resume_mode: job["resume_mode"] = A.resume_mode
                        if A.wrap: job["wrap"] = A.wrap
                        if A.proxy_args and job.get("proxy"): job["proxy_args"] = A.proxy_args.split()
                        # App 里播放器前面还有一层本机代理（连接常热；app-pre：手指落下时已经把片头取回来了）
                        if mode in ("app", "app-pre"):
                            if "url" not in job: runs.append({"error": "这部片还没备好"}); continue
                            job["proxy"] = "prefetch" if mode == "app-pre" else "warm"
                        if mode.endswith("-precise"): job["precise"] = True
                        r = one(job); runs.append(r); save()
                        # Jellyfin：这次播放起的转码停掉，下一次从头来
                        if mode in JF_MODES:
                            try: jf_api("/Videos/ActiveEncodings?deviceId=bench1", "DELETE")
                            except Exception: pass
                        log(key, r)
    finally:
        docker_down()

main()
