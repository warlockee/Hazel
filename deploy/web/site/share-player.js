// 分享页和网页片库共用的播放器：用浏览器自己的控制条（全屏、画中画、投屏、字幕菜单都是现成的），数据来自直连。
// 两条路：能直接放的 MP4 → 经 Service Worker 当普通文件放；其余格式，或者没有 Service Worker 的地方
// （iPhone 上聊天软件自带的浏览器）→ 服务器切片，hls.js 直接从直连通道取。
import { T, el } from "./share-ui.js";

const tab = Array.from(crypto.getRandomValues(new Uint8Array(8)), (x) => x.toString(16).padStart(2, "0")).join("");
let worker;
/** 能不能用 Service Worker。第一次叫的时候装上，之后都是同一个结果 */
export const ready = (link) => worker ??= (async () => {
  const sw = navigator.serviceWorker; if (!sw) return false;
  try {
    sw.addEventListener("message", (e) => {
      const m = e.data, port = e.ports[0];
      if (m.who) return void (m.who === tab && port.postMessage(1));
      if (m.tab !== tab) return;
      const q = link.request({ path: m.path, range: m.range }, m.credit, (x) => port.postMessage(x, x.chunk ? [x.chunk] : []));
      port.onmessage = ({ data: d }) => (d.abort ? q.abort() : q.more(d.more));
    });
    sw.startMessages?.();
    await sw.register("/share-sw.js", { scope: "/s/" });
    if (!sw.controller) await Promise.race([new Promise((r) => sw.addEventListener("controllerchange", r, { once: true })), new Promise((_, no) => setTimeout(no, 3000))]);
    setInterval(() => sw.controller?.postMessage(1), 10000);
    return true;
  } catch { return false; }
})();

const loader = (link) => class {
  constructor() { const z = () => ({ start: 0, first: 0, end: 0 }); this.stats = { aborted: false, loaded: 0, retry: 0, total: 0, chunkCount: 0, bwEstimate: 0, loading: z(), parsing: { start: 0, end: 0 }, buffering: z() }; this.box = {}; }
  destroy() { this.abort(); }
  abort() { if (!this.over) { this.over = this.stats.aborted = true; this.box.req?.abort(); } }
  load(ctx, _, cb) {
    const s = this.stats, u = new URL(ctx.url); this.context = ctx; s.loading.start = performance.now();
    // 一段切片有十来秒、好几 MB：边收边交，不等收完（慢网上第一个画面早好几秒）
    let held = [], n = 0, fed = false;
    const feed = () => { if (!n || this.over) return; const all = new Uint8Array(n); let o = 0; for (const c of held) { all.set(new Uint8Array(c), o); o += c.byteLength; } held = []; n = 0; fed = true; cb.onProgress(s, ctx, all.buffer, null); };
    this.box.onchunk = (c, head) => {
      s.loading.first ||= performance.now(); s.loaded += c.byteLength;
      if (!cb.onProgress || ctx.responseType !== "arraybuffer" || head?.status >= 300) return false;
      held.push(c); n += c.byteLength; if (n >= 131072) feed(); return true;
    };
    link.fetch(u.pathname + u.search, ctx.rangeEnd ? { range: `bytes=${ctx.rangeStart}-${ctx.rangeEnd - 1}` } : {}, this.box).then(async (r) => {
      feed(); const data = fed ? new ArrayBuffer(0) : ctx.responseType === "arraybuffer" ? await r.blob.arrayBuffer() : (await r.blob.text()).replace(/#EXT-X-TARGETDURATION:\d+(?![\s\S]*#EXT-X-ENDLIST)/, "#EXT-X-TARGETDURATION:1"); // 还在切：一秒问一次有没有新的
      if (this.over) return; this.over = true;
      s.loading.end = performance.now(); s.loading.first ||= s.loading.end; s.total = s.loaded;
      if (r.status >= 300) return cb.onError({ code: r.status, text: "" }, ctx, null, s);
      cb.onSuccess({ url: ctx.url, data, code: r.status }, s, ctx, null);
    }, () => { if (!this.over) { this.over = true; cb.onError({ code: 0, text: "lost" }, ctx, null, s); } });
  }
};

const stamp = (s) => new Date(Math.max(0, s) * 1000).toISOString().slice(11, 23);
function vtt({ cues }, zh) {
  const safe = (x) => String(x).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/-->/g, "→").replace(/\n{2,}/g, "\n");
  return "WEBVTT\n\n" + cues.map((c) => `${stamp(c.s)} --> ${stamp(c.e)}\n${safe(zh && c.z ? `${c.z}\n${c.t}` : c.t)}\n`).join("\n");
}

export class Player {
  constructor(link, root) {
    this.link = link; this.v = el("video", { controls: true, playsInline: true, preload: "auto" });
    this.msg = el("div", { className: "msg", role: "status" }); this.snd = el("button", { className: "snd", hidden: true, type: "button" }, T("打开声音", "Turn on sound"));
    this.hint = el("p", { className: "hint", hidden: true }); root.replaceChildren(this.v, this.msg, this.snd); root.after(this.hint);
    const v = this.v; this.snd.onclick = () => { v.muted = false; this.snd.hidden = true; v.play().catch(() => {}); };
    v.addEventListener("volumechange", () => { if (!v.muted) this.snd.hidden = true; });
    v.addEventListener("playing", () => { link.mark("picture"); this.shown = true; this.say(""); });
    v.addEventListener("timeupdate", () => { if (!v.seeking) this.last = v.currentTime; });
    v.addEventListener("seeking", () => { clearTimeout(this.snapT); this.snapT = setTimeout(() => this.snap(), 80); });
    v.addEventListener("ended", () => { this.keep(0); this.onended?.(); });
    v.addEventListener("error", () => this.broke());
    v.addEventListener("loadeddata", () => { if (!v.videoWidth) this.broke(true); }); // 只认出了声音，画面全黑：不会报错，得自己看出来
    link.calm = () => { for (let i = 0; i < v.buffered.length; i++) if (v.buffered.start(i) <= v.currentTime + 0.1 && v.buffered.end(i) - v.currentTime > 10) return !v.seeking; return false; };
    link.onlost = () => { if (v.readyState < 3 || v.seeking) this.say(T("网络变了，正在重新连上…", "Network changed. Reconnecting…")); };
    link.onback = () => { if (this.shown) this.say(""); };
    addEventListener("pagehide", () => this.keep());
    setInterval(() => this.tick(), 1000);
  }
  say(x, low = false) { this.msg.textContent = x; this.msg.classList.toggle("low", low); } // low：写在下面，让开正中间的播放键
  keep(t = this.v.currentTime) { if (!this.id || !(this.v.duration > 0)) return; try { if (t > 20 && t < this.v.duration - 30) localStorage.setItem("hz-pos-" + this.id, Math.floor(t)); else if (t === 0 || t >= this.v.duration - 30) localStorage.removeItem("hz-pos-" + this.id); } catch {} }
  /** ask(切片?) → {kind, url, duration}；keys() → {keys: 关键帧时刻}；id 记住看到哪；from 从第几秒开始 */
  async play({ ask, keys, id, from = 0 }) {
    this.stop(); const run = (this.run = {}); this.keys = null; this.last = this.froze = this.tries = 0; this.ask = ask; this.id = id; this.shown = false; this.say(T("正在打开…", "Opening…"));
    let kept = 0; try { kept = Number(localStorage.getItem("hz-pos-" + id)) || 0; } catch {}
    this.at = kept || from; this.sliced = !(await ready(this.link));
    await this.load(run);
    if (this.kind === "file") keys?.().then((x) => { if (run === this.run) this.keys = x.keys; }).catch(() => {});
  }
  async load(run = this.run) {
    const w = await this.ask(this.sliced); if (run !== this.run) return;
    this.total = w.duration; this.kind = w.kind; this.moved = performance.now();
    if (w.kind === "file") { this.v.src = `/s/p/${tab}${w.url}`; this.v.load(); } else await this.slices(w.url, run);
    if (run !== this.run) return;
    this.enter(run); this.start(run);
  }
  async slices(url, run) {
    if (!window.Hls) await new Promise((ok, no) => document.head.append(el("script", { src: "/hls.js", onload: ok, onerror: () => no(Object.assign(new Error("signal"), { link: true })) })));
    if (run !== this.run) return;
    if (!window.Hls.isSupported()) throw Object.assign(new Error("browser"), { link: true });
    const L = loader(this.link), h = (this.hls = new window.Hls({ loader: L, enableWorker: false, startPosition: this.at || 0, maxBufferLength: 45, maxMaxBufferLength: 90, backBufferLength: 30, liveDurationInfinity: false }));
    h.config.progressive = true; // 写在上面会被它关掉（它不知道我们自己的 loader 会边收边交）
    let healed = 0;
    h.on("hlsError", (_, d) => {
      if (!d.fatal || h !== this.hls) return;
      if (d.type === "mediaError" && healed++ < 2) return h.recoverMediaError();
      if (d.type === "networkError" && healed++ < 5) return void setTimeout(() => h === this.hls && h.startLoad(), 1000);
      this.say(T("这部片在这个浏览器里放不出来，换一个浏览器试试。", "This browser can't play this film. Try another browser."));
    });
    h.on("hlsLevelUpdated", (_, d) => {
      this.growing = d.details.live; this.hint.hidden = !this.growing;
      const m = Math.round(this.total / 60); this.hint.textContent = T(`后面的部分还在准备，进度条会慢慢变长（全片 ${m} 分钟）。`, `The rest is still being prepared, so the timeline will keep growing (${m} min in total).`);
    });
    h.loadSource(new URL(url, location.origin).href); h.attachMedia(this.v);
  }
  /** 跳远了、那儿又还没下载：落到前面最近的关键帧。从那里起就有画面，不用等到你点的那一秒——慢网上差好几秒 */
  snap() {
    const v = this.v, to = v.currentTime; if (to === this.exact || Math.abs(to - this.exact) < 0.05) return; // 一起看要的就是这个位置
    if (!v.seeking || Math.abs(to - (this.last || 0)) < 15) return;
    for (let i = 0; i < v.buffered.length; i++) if (v.buffered.start(i) <= to && to < v.buffered.end(i)) return;
    const k = this.hls ? this.hls.levels[0]?.details?.fragments.map((f) => f.start) : this.keys; if (!k?.length) return;
    let lo = 0, hi = k.length; while (lo < hi) { const m = (lo + hi) >> 1; k[m] <= to ? (lo = m + 1) : (hi = m); }
    const at = k[lo - 1] + 0.02; if (to - at > 0.4 && to - at < 25) v.currentTime = at;
  }
  /** 从上次看到的地方（或分享的人指定的地方）开始。切片还没切到那里就等一等 */
  enter(run) {
    const v = this.v, to = this.at; if (!(to > 0)) return;
    const go = () => {
      if (run !== this.run || v.currentTime > 5) return true;
      const end = v.seekable.length ? v.seekable.end(v.seekable.length - 1) : 0;
      if (v.readyState >= 2 && end > to) { v.currentTime = to; return true; }
    };
    const t = setInterval(() => { if (go()) clearInterval(t); }, 100); setTimeout(() => clearInterval(t), 60000);
  }
  async start(run) {
    const v = this.v; v.muted = false;
    // 切片的第一帧往往不在 0 秒整，播放头要先挪过去。Safari 要是已经在等着放了，这一挪就冻在那儿（看着在放，时间不走）：先就位再放
    if (this.hls) for (let i = 0; i < 160 && run === this.run; i++) {
      const b = v.buffered; if (b.length && !this.at && v.currentTime < b.start(0)) v.currentTime = b.start(0) + 0.01;
      if (b.length && v.readyState >= 2 && !v.seeking) break; await new Promise((r) => setTimeout(r, 25));
    }
    if (run !== this.run) return;
    try { await v.play(); } catch (e) {
      if (run !== this.run || e.name === "AbortError") return;
      v.muted = true; // 浏览器不许一打开就出声：先静音放起来，给个按钮
      try { await v.play(); this.snd.hidden = false; } catch { v.muted = false; this.say(T("点一下播放", "Tap play to start"), true); }
    }
  }
  /** 服务器给的字幕（{cues: [{s, e, t 原文, z 中文}]}）变成浏览器自带的字幕轨 */
  cues(c) {
    if (!this.run || !c.cues?.length) return;
    const text = vtt(c, T(true, false));
    this.track?.remove(); if (this.trackUrl) URL.revokeObjectURL(this.trackUrl);
    this.trackUrl = URL.createObjectURL(new Blob([text], { type: "text/vtt" }));
    this.v.append(this.track = el("track", { kind: "subtitles", label: T("字幕", "Subtitles"), srclang: T("zh", "en"), src: this.trackUrl, default: true })); this.track.track.mode = "showing";
  }
  /** 直接放不行就改走切片，从同一个地方接着放 */
  broke(blind = false) {
    if (this.kind !== "file" || !(this.v.error || blind)) return;
    // Safari 偶尔不接受「给的比要的短」的回应（见 share-sw.js 的 bite）。老 iPhone 放不了切片，那就原样再试几次
    if (!window.ManagedMediaSource && !window.MediaSource && this.tries++ < 4) { this.at = this.v.currentTime || this.at; return void this.load().catch((e) => this.onfail?.(e)); }
    if (this.sliced) return this.say(T("这部片在这个浏览器里放不出来，换一个浏览器试试。", "This browser can't play this film. Try another browser."));
    this.fell = `${blind ? "没画面" : `${this.v.error.code} ${this.v.error.message}`} ${this.v.currentTime}`; // 给测试看
    this.mine = performance.now(); this.at = this.v.currentTime || this.at; this.sliced = true; this.load().catch((e) => this.onfail?.(e));
  }
  tick() {
    const v = this.v, L = this.link; if (!this.run) return;
    if (!v.paused && ++this.n % 5 === 0) this.keep();
    // 数据够、没暂停，时间却不走：重新按一次播放
    if (this.shown && !v.paused && !v.ended && v.readyState >= 3 && !v.seeking && v.currentTime === this.was) { if (++this.froze >= 2) { this.froze = 0; this.mine = performance.now(); v.pause(); v.play().catch(() => {}); } } else this.froze = 0;
    this.was = v.currentTime;
    // 该动却不动、也没有数据进来：叫它重新要一次
    if (v.paused || (v.readyState >= 3 && !v.seeking) || L.busy || L.bytes !== this.seen) { this.seen = L.bytes; this.moved = performance.now(); return; }
    if (this.shown && performance.now() - this.moved > 1500) this.say(T("正在加载…", "Loading…"));
    if (performance.now() - this.moved > 9000) { this.moved = performance.now(); if (this.hls) { this.hls.stopLoad(); this.hls.startLoad(); } else if (v.currentSrc) { this.mine = performance.now(); this.at = v.currentTime; const s = v.src; v.src = s; this.enter(this.run); v.play().catch(() => {}); } }
  }
  stop() {
    this.keep(); this.run = null; this.n = 0; this.hls?.destroy(); this.hls = null; this.growing = false; this.hint.hidden = true; this.track?.remove(); this.track = null; this.snd.hidden = true;
    if (this.v.src) { this.v.removeAttribute("src"); this.v.load(); }
  }
}
