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
网络：lan = 不限；wan = 往返延迟 60ms、下行 20Mbit、瓶颈处排队约 120ms（tc netem，加在容器网卡上）。
每次播放：打开 → 首帧 → 跳到 6:03 → 跳到 6:37 → 跳回 1:01（都是按绝对位置跳，和 App 一样；故意不落在 6 秒分段的边界上），量每一步「下命令到新画面出来」。"""
import argparse, json, os, shutil, signal, subprocess, sys, time, urllib.request

ap = argparse.ArgumentParser()
ap.add_argument("--work", required=True); ap.add_argument("--runs", type=int, default=3)
ap.add_argument("--old", default=""); ap.add_argument("--only", default="")
ap.add_argument("--proxy-cli", default="", help="App 的本机代理编出来的可执行文件（dart compile exe flutter_proto/tool/proxy_cli.dart），测 app / app-pre 要")
ap.add_argument("--nets", default="lan,wan"); ap.add_argument("--modes", default="vlc-file,vlc-fast-file,hazel-file,old-first,new-first,new-ready")
ap.add_argument("--seeks", default="363,397,61"); ap.add_argument("--out", default="results.json")
ap.add_argument("--tag", default="", help="容器 / 网络名字的后缀：几份测速同时跑（各用各的工作目录）时互不相干")
ap.add_argument("--hold", action="store_true", help="搭好环境（第一种网络）就停住，手工调试用；Ctrl-C 收摊")
A = ap.parse_args()
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WORK = os.path.abspath(A.work); LIB = os.path.join(WORK, "lib"); OUT = os.path.join(WORK, A.out)
PORTS = {"new-ready": 18112, "new-ready-precise": 18112, "app": 18112, "app-pre": 18112, "old-first": 18113, "new-first": 18114}
SEEKS = A.seeks
T = ("-" + A.tag) if A.tag else ""
NET, BACK, PROXY, PLAYER = "hazel-bench" + T, "hazel-bench-back" + T, "hazel-bench-proxy" + T, "hazel-bench-player" + T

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
            if urllib.request.urlopen(f"http://{srv_ip[mode]}:8080/health", timeout=1).status == 200: return
        except Exception: time.sleep(0.1)
    raise SystemExit(f"{mode} 服务端起不来：docker logs {srv_name(mode)}")
def stop_server(mode):
    sh("docker", "rm", "-f", srv_name(mode), check=False)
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

# ── 容器和网络 ──
def docker_up():
    docker_down()
    sh("docker", "network", "create", NET); sh("docker", "network", "create", BACK)
    conf = os.path.join(WORK, "nginx.conf")
    ups = "".join(f"""
  server {{ listen {p}; location / {{ set $up hazel-bench-srv-{p}{T}; proxy_pass http://$up:8080; proxy_set_header Host $http_host; proxy_http_version 1.1; proxy_set_header Connection ""; proxy_buffering off; proxy_read_timeout 300; }} }}""" for p in sorted(set(PORTS.values())))
    open(conf, "w").write(f"""worker_processes 2; pid /tmp/nginx.pid; error_log /dev/stderr warn;
events {{ worker_connections 256; }}
http {{ access_log off; sendfile on; default_type application/octet-stream; resolver 127.0.0.11 valid=1s;
  server {{ listen 8101; root /srv/media; }}{ups}
}}
""")
    # 代理有两块网卡：前面那块对着播放器（限速 / 延迟只加在这块上），后面那块对着服务端
    sh("docker", "run", "-d", "--name", PROXY, "--network", NET, "--cap-add", "NET_ADMIN",
       "-v", f"{LIB}:/srv/media:ro", "-v", f"{conf}:/etc/nginx/nginx.conf:ro", "hazel-bench", "nginx", "-g", "daemon off;")
    sh("docker", "network", "connect", BACK, PROXY)
    sh("docker", "run", "-d", "--name", PLAYER, "--network", NET, "--cap-add", "NET_ADMIN", "-v", f"{os.path.dirname(os.path.abspath(__file__))}:/bench:ro", *(["-v", f"{A.proxy_cli}:/usr/local/bin/proxy_cli:ro"] if A.proxy_cli else []), "hazel-bench", "sleep", "infinity")
def docker_down():
    for c in (PROXY, PLAYER, *("hazel-bench-srv-%d%s" % (p, T) for p in set(PORTS.values()))): sh("docker", "rm", "-f", c, check=False)
    for n in (NET, BACK): sh("docker", "network", "rm", n, check=False)
def iface(container):
    """容器里接在测速网络上的那块网卡"""
    ip = sh("docker", "inspect", "-f", f'{{{{(index .NetworkSettings.Networks "{NET}").IPAddress}}}}', container).stdout.strip()
    for l in sh("docker", "exec", container, "ip", "-o", "-4", "addr").stdout.splitlines():
        if f" {ip}/" in l: return l.split()[1]
    raise SystemExit("找不到网卡")
def set_net(net):
    for c in (PROXY, PLAYER):
        dev = iface(c)
        sh("docker", "exec", c, "tc", "qdisc", "del", "dev", dev, "root", check=False)
        if net == "wan":   # 往返 60ms（两头各 30ms）；下行（代理 → 播放器）20Mbit
            extra = ["rate", "20mbit"] if c == PROXY else []
            sh("docker", "exec", c, "tc", "qdisc", "add", "dev", dev, "root", "netem", "delay", "30ms", *extra, "limit", "250")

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
        if any(m in modes for m in ("new-ready", "new-ready-precise", "app", "app-pre")):
            start_server("new-ready", clean=False); ids("new-ready"); wait_pregen(); idmap["new-ready"] = idmap["new-ready-precise"] = idmap["app"] = idmap["app-pre"] = ids("new-ready")   # 备完再取一次：备好的片子列表里才带播放地址
        for m in ("old-first", "new-first"):
            if m in modes: start_server(m, clean=True); idmap[m] = ids(m); stop_server(m)
        for net in A.nets.split(","):
            set_net(net)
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
                        elif mode in ("hazel-file", "hazel-file-precise"): job = {"player": "mpv", "url": f"http://{PROXY}:8101/bench/{f}"}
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
                        # App 里播放器前面还有一层本机代理（连接常热；app-pre：手指落下时已经把片头取回来了）
                        if mode in ("app", "app-pre"):
                            if "url" not in job: runs.append({"error": "这部片还没备好"}); continue
                            job["proxy"] = "prefetch" if mode == "app-pre" else "warm"
                        if mode.endswith("-precise"): job["precise"] = True
                        r = one(job); runs.append(r); save()
                        log(key, r)
    finally:
        docker_down()

main()
