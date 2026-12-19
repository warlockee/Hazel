#!/usr/bin/env python3
"""在测速容器里跑一次播放，量首帧和跳转延迟。参数是一个 JSON：
   {"player": "mpv"|"vlc", "url": "...", "api": {"endpoint": "...", "path": "..."}（可选，先问 Hazel 服务端要播放地址）, "seeks": "360,+30,60"}
   输出一行 JSON：{"api": 秒, "first": 秒, "seeks": [秒…], "error": "…"}。首帧 = 问地址的时间 + 播放器从拿到地址到第一帧画面。"""
import base64, ctypes, json, subprocess, sys, time, urllib.request

# 和 App 里一样的 mpv 设置（flutter_proto/lib/desktop/mpv_backend.dart）
HAZEL_MPV = ["--cache=yes", "--demuxer-max-bytes=150MiB", "--demuxer-max-back-bytes=50MiB", "--network-timeout=20",
             "--stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_delay_max=5,multiple_requests=1", "--vd-lavc-threads=6", "--demuxer-lavf-analyzeduration=0.1", "--hr-seek=no", "--cache-on-disk=no"]

def play_api(api):
    env = json.dumps({"method": "GET", "path": api["path"]}).encode()
    t = time.time()
    r = urllib.request.urlopen(urllib.request.Request(api["endpoint"] + "/api/edge/request", env, {"content-type": "application/json"}), timeout=120)
    d = json.load(r)
    if not d.get("data") or not d["data"].get("video_url"): raise RuntimeError("play api: " + str(d.get("msg")))
    return d["data"]["video_url"], time.time() - t

# FFmpeg 7 起才有的开关（算时长只读末尾 50KB）；App 里按播放器的 FFmpeg 版本决定开不开，这里用 ff6 模拟老版本
FF7 = ["--demuxer-lavf-o=duration_probesize=50000"]

def run_mpv(url, seeks, precise=False, ff6=False, stock=False):
    # stock：原版 mpv，什么设置都不带（只是不出画面和声音，和别的方式一样）
    tuned = [] if stock else [*HAZEL_MPV, *([] if ff6 else FF7), *(["--hr-seek=yes"] if precise else [])]
    p = subprocess.run(["mpv", "--no-config", "--idle=yes", "--vo=null", "--ao=null", "--no-terminal", "--msg-level=all=no,bench=info", "--terminal=yes",
                        *tuned, "--script=/bench/bench.lua", f"--script-opts=bench-url={url},bench-seeks={seeks.replace(",", "/")}"],
                       capture_output=True, text=True, timeout=180)
    line = next((l for l in p.stdout.splitlines() if "BENCH " in l), None)
    if line is None: raise RuntimeError("mpv 没有输出结果: " + (p.stdout + p.stderr)[-300:])
    parts = line.split("BENCH ", 1)[1].split(",")
    err = parts.pop() if parts and parts[-1] in ("ERROR", "TIMEOUT") else None
    vals = [float(x) for x in parts if x]
    return vals, err

def run_vlc(url, seeks, fast=False, wrap=0):
    import vlc
    W, H = 320, 180
    buf = ctypes.create_string_buffer(W * H * 4)
    shown = []          # 每一帧送显的 (时刻, 画面左上角时间码读出来的秒数)
    def stamp():
        # 样片左上角有 10 个 32x32 的黑白方块（1080p 下），二进制表示第几秒；这里画面缩到了 320x180，每块约 5 像素，读块中心
        v = 0
        for i in range(10):
            x, y = int((i * 32 + 16) * W / 1920), int(16 * H / 1080)
            if buf.raw[(y * W + x) * 4 + 1] > 128: v |= 1 << i
        return v
    @vlc.CallbackDecorators.VideoLockCb
    def lock(opaque, planes):
        planes[0] = ctypes.addressof(buf)
        return None
    @vlc.CallbackDecorators.VideoUnlockCb
    def unlock(opaque, picture, planes): pass
    @vlc.CallbackDecorators.VideoDisplayCb
    def display(opaque, picture): shown.append((time.time(), stamp()))
    inst = vlc.Instance("--aout=adummy", "--quiet", "--no-video-title-show", "--no-sub-autodetect-file", "--no-snapshot-preview", *(["--input-fast-seek"] if fast else []))
    mp = inst.media_player_new()
    mp.video_set_callbacks(lock, unlock, display, None)
    mp.video_set_format("RV32", W, H, W * 4)
    failed = []
    mp.event_manager().event_attach(vlc.EventType.MediaPlayerEncounteredError, lambda e: failed.append(1))
    mp.set_media(inst.media_new(url))
    def wait(pred, limit=120):
        t = time.time()
        while time.time() - t < limit:
            if failed: return "ERROR"
            if pred(): return None
            time.sleep(0.002)
        return "TIMEOUT"
    vals = []
    t0 = time.time(); mp.play()
    err = wait(lambda: shown)
    if not err and mp.get_length() <= 0 and (time.sleep(2) or mp.get_length() <= 0):
        vals.append(shown[0][0] - t0); err = "NOSEEK"      # 不知道总时长，按时间跳不了（VLC 播 HTTP 上的 TS 就是这样）
    elif not err:
        vals.append(shown[0][0] - t0)
        for s in seeks.split(","):
            time.sleep(1.5)
            target = shown[-1][1] + float(s[1:]) if s.startswith("+") else float(s)
            t0 = time.time(); mp.set_time(int(target * 1000))
            if wrap: target %= wrap   # 接出来的长片：画面上的时间码每 wrap 秒重来一次（目标别选在离整圈 20 秒以内的地方）
            # 新位置的第一帧：跳转命令之后送显、时间码落在目标附近的第一帧（VLC 默认跳到目标之前最近的关键帧，所以允许早一些）
            hit = lambda: next((t for t, sec in shown if t > t0 and target - 20 <= sec <= target + 5), None)
            err = wait(lambda: hit() is not None)
            if err: break
            vals.append(hit() - t0)
    mp.stop()
    return vals, err

def main():
    job = json.loads(sys.argv[1])
    out = {"api": 0.0}
    try:
        url = job.get("url")
        if job.get("api"):
            url, out["api"] = play_api(job["api"])
            out["kind"] = "hls" if ".m3u8" in url else "file"
        seeks = job.get("seeks", "360,+30,60")
        px = None
        if job.get("proxy"):
            px = subprocess.Popen(["proxy_cli", url, *({"prefetch": ["--prefetch"], "cold": ["--cold"]}.get(job["proxy"], [])), *([] if job.get("ff6") else ["--ffmpeg7"])], stdout=subprocess.PIPE, text=True)
            url = px.stdout.readline().split("URL ", 1)[1].strip()
            if "READY" not in px.stdout.readline(): raise RuntimeError("本机代理没起来")
        vals, err = run_mpv(url, seeks, precise=bool(job.get("precise")), ff6=bool(job.get("ff6")), stock=job["player"] == "mpv-stock") if job["player"].startswith("mpv") else run_vlc(url, seeks, fast=job["player"] == "vlc-fast", wrap=int(job.get("wrap", 0)))
        if px: px.kill()
        if vals: out["first"] = round(vals[0] + out["api"], 3); out["seeks"] = [round(v, 3) for v in vals[1:]]
        if err: out["error"] = err
    except Exception as e:
        out["error"] = str(e)[:300]
    out["api"] = round(out["api"], 3)
    print("RESULT " + json.dumps(out))

main()
