// 一起看：服务器记着「放到哪、几点定的」（net/cmd/hazel-net/web/room.go），每个人各自往那儿靠。差一点就悄悄放快 / 放慢，差多了才跳。
// 用的是浏览器自带的控制条，所以要分清哪些是人按的（告诉大家）、哪些是这里自己动的（不算）。
import { H, T, copy, el } from "./share-ui.js";

const clock = (s) => { const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, x = String(Math.floor(s % 60)).padStart(2, "0"); return h ? `${h}:${String(m).padStart(2, "0")}:${x}` : `${m}:${x}`; };
const apple = /AppleWebKit/.test(navigator.userAgent) && !/Chrom|Android/.test(navigator.userAgent); // iPad 也自称 Macintosh，靠能不能触屏分开

export class Together {
  /** box：画面下面那一条；screen：画面（有人等着时，邀请盖在上面） */
  constructor(link, player, box, screen) {
    Object.assign(this, { link, player, v: player.v, box, screen, st: null, on: false, off: 0, best: 1e9, mine: 0, stalled: false, jumped: 0, turned: 0, no: false });
    const v = this.v; let n = 0;
    link.onsync = (h) => this.use(h); if (link.sync) this.use(link.sync);
    setInterval(() => { if (n++ < 8 || n % 4 === 0) this.ping(); }, 250); setInterval(() => this.tick(), 100);
    // 切去别的 App：不拖着大家等，回来自己追上
    document.addEventListener("visibilitychange", () => { if (!this.on) return; if (document.hidden) { this.stalled = false; this.say({ t: "ready" }); } else this.fresh = true; });
    this.saw = v.paused; for (const e of ["play", "pause", "emptied"]) v.addEventListener(e, () => { this.saw = v.paused; });
    v.addEventListener("play", () => { this.held = false; this.hand("play"); }); v.addEventListener("pause", () => this.hand("pause"));
    v.addEventListener("seeking", () => { clearTimeout(this.seekT); if (this.on && !(Math.abs(v.currentTime - this.player.exact) < 0.05) && performance.now() - (this.player.mine || 0) > 400) this.seekT = setTimeout(() => { this.seekT = 0; this.hand("seek", true); }, 130); else this.seekT = 0; }); // 正拖着：先别去纠正它
    // iPhone 退出全屏会顺手暂停，不算人按的。有的 App 只许全屏放：在那里退出全屏就是不看了，算暂停；不然刚退出来又被拽回全屏，永远点不到「退出一起看」
    v.addEventListener("webkitendfullscreen", () => { if (matchMedia("(-webkit-video-playable-inline)").matches) this.left = performance.now(); });
  }
  say(o) { if (this.ch?.readyState === "open") try { this.ch.send(JSON.stringify(o)); } catch {} }
  wall() { return performance.timeOrigin + performance.now(); }
  now() { return this.wall() + this.off; } // 服务器的钟
  ping() { this.say({ t: "ping", c: this.wall() }); }
  /** 接下来这一小会儿的变化是程序弄的 */
  me() { this.mine = performance.now(); }
  own() { return performance.now() - Math.max(this.mine, this.player.mine || 0) < 400; }
  /** sy：我说的话和对钟；st：服务器说的状态，丢一条不耽误后面的 */
  use({ sy: ch, st, early }) {
    const got = (e) => { if (this.ch !== ch) return; this.link.heard = performance.now(); this.hear(JSON.parse(e.data)); };
    this.ch = ch; this.best = 1e9; this.seq = 0; ch.onmessage = st.onmessage = got;
    const hi = () => { this.ping(); if (!this.on) return; this.stalled = false; this.enter(this.st); };
    if (ch.readyState === "open") hi(); else ch.onopen = hi; // 断线回来：没别人就按我这边的来，有别人就跟上
    for (let i = 0; i < 6; i++) setTimeout(() => this.ping(), i * 80);
    queueMicrotask(() => early.forEach(got));
  }
  enter(s) { this.say({ t: "join", pos: this.v.currentTime, playing: s?.playing ?? !this.v.paused }); }
  hear(m) {
    if (m.t === "pong") { const rtt = this.wall() - m.c; this.best *= 1.02; if (rtt <= this.best) { this.best = rtt; this.off = m.s + rtt / 2 - this.wall(); } return; }
    if (m.t !== "state" || m.seq <= this.seq) return; this.seq = m.seq; // 同一条会来几遍，也可能旧的后到
    const was = this.st; this.st = m; if (this.on && !m.in) this.enter(was); // 刚连上那一下，服务器可能还没登记我就收到了「进房间」，那句会被丢掉。多说一遍没关系
    if (this.on && m.in) {
      const solo = m.peers <= 1 && (!was || was.peers <= 1); if (!solo) this.fresh = true;
      if (m.peers > 1 && this.waiting) { this.waiting = false; this.act("play", this.v.currentTime); } // 等的人来了，一起开始
      if (!m.me && was && m.seq !== was.seq) this.news(m, was);
    }
    this.draw(); this.tick();
  }
  news(m, was) {
    const x = m.did === "join" && m.peers > was.peers ? T("对方来了", "They're here") : m.peers < was.peers ? T("对方离开了", "They left") : m.did === "pause" && was.playing && !m.playing ? T("对方暂停了", "They paused") : m.did === "play" && !was.playing && m.playing ? T("对方继续放了", "They pressed play") : m.did === "seek" && Math.abs(m.pos - this.at(was)) > 2 ? T(`对方跳到了 ${clock(m.pos)}`, `They jumped to ${clock(m.pos)}`) : "";
    if (x) { this.note = x; clearTimeout(this.noteT); this.noteT = setTimeout(() => { this.note = ""; this.draw(); }, 5000); }
  }
  at(s) { return s.playing && !s.waiting ? s.pos + Math.max(0, this.now() - s.at) / 1000 : s.pos; }
  /** 人按了控制条 */
  hand(what, sure) {
    const v = this.v; if (!this.on || !this.st || v.ended || !this.player.shown || (!sure && this.own())) return;
    if (what === "pause" && (document.hidden || v.seeking)) return; // 锁屏、来电话、切走：不算
    if (what === "pause" && performance.now() - (this.left || -1e9) < 1500) return void (this.fresh = true);
    if (what === "play" && this.waiting) this.waiting = false;
    this.act(what, v.currentTime);
  }
  /** 自己的操作当场生效，不等服务器回话 */
  act(t, pos) { this.say({ t, pos }); this.st = { ...this.st, pos, at: this.now(), playing: t === "seek" ? this.st.playing : t === "play" }; this.jumped = performance.now(); this.note = ""; this.draw(); }
  go(pos) { this.me(); this.jumped = this.seekAt = performance.now(); this.player.exact = pos; this.v.currentTime = pos; }
  // 还没放起来又叫停（等对方加载）也算 play() 失败，那不是不许出声，别去关声音
  play() { this.me(); this.v.play().catch((e) => { if (e.name === "AbortError") return; this.v.muted = true; this.me(); this.v.play().then(() => (this.player.snd.hidden = false)).catch(() => {}); }); }
  pause() { this.me(); if (!this.v.paused) this.held = true; this.v.pause(); } // held：是这里停的，不是人停的
  ahead() { const v = this.v; for (let i = 0; i < v.buffered.length; i++) if (v.buffered.start(i) <= v.currentTime + 0.1 && v.buffered.end(i) > v.currentTime) return v.buffered.end(i) - v.currentTime; return 0; }
  tick() {
    const v = this.v, s = this.st, t = performance.now(); if (!this.on || !s?.in || !v.duration || !this.player.shown || this.seekT) return;
    if (v.paused !== this.saw) return; // 人刚按了暂停 / 播放，浏览器还没来得及说：这时候去「纠正」，就把人按的那一下吃掉了
    if (v.ended && s.playing) return;
    const want = this.at(s), d = v.currentTime - want;
    if (s.peers <= 1 && !s.waiting) { // 房间里就我一个：普通播放器怎么放就怎么放，只把「放到哪了」记准，后来的人好对上
      this.stalled = false; this.low = 0; this.rate(1); this.drift = 0; this.fresh = false;
      if (s.playing && v.paused && this.held) return this.play(); // 刚才停着是在等对方，对方走了就接着放。当成人按的暂停报上去，对方回来也一直停着
      if (!v.seeking && v.readyState >= 3 && (Math.abs(d) > 0.3 || s.playing === v.paused) && t - (this.told || 0) > 1000 && !this.own()) { this.told = t; s.pos = v.currentTime; s.at = this.now(); s.playing = !v.paused; this.say({ t: s.playing ? "play" : "pause", pos: s.pos, quiet: true }); }
      return;
    }
    if (!v.seeking) this.seekAt = this.again = 0; else if (!this.seekAt || this.link.busy) this.seekAt = t;
    if (this.seekAt && t - this.seekAt > 4000 * 2 ** (this.again || 0)) { this.again = (this.again || 0) + 1; return this.go(want); } // 一次跳转卡在半路：重跳
    // 卡住了告诉大家，攒够了再一起走
    const bad = v.seeking || v.readyState < 3; this.low = bad ? this.low || t : 0;
    if (s.playing && !this.stalled && bad && !document.hidden && t - this.low > 250) { this.stalled = true; this.say({ t: "stall" }); }
    if (this.stalled && !v.seeking && (this.ahead() > 1.5 || v.duration - v.currentTime < 2)) { this.stalled = false; this.say({ t: "ready" }); }
    if (!(s.playing && !s.waiting && this.now() >= s.at)) { // 该停着：暂停了，或者在等谁
      if (!v.paused) this.pause();
      if (Math.abs(d) > 0.04 && (this.fresh || (!v.seeking && t - this.jumped > 1500))) this.go(want);
      return void (this.fresh = false);
    }
    this.fresh = false; if (v.paused) this.play();
    if (v.seeking || v.readyState < 3) return;
    if (Math.abs(d) > 1 && t - this.jumped > 2500) return this.go(want + 0.1);
    this.drift = d; this.steer(d, t);
  }
  rate(x) { if (this.v.playbackRate !== x) this.v.playbackRate = x; }
  /** 悄悄放快 / 放慢。Safari 每换一次速度画面都要愣一下（iPhone 上切片的片子不到 0.1 秒，直接放的 MP4 和 Mac 上三五百毫秒），
      一直微调就一直愣、越调越远；不去碰它，自己就稳稳地只差几十毫秒。所以差得够多才换，走到头再换回来。
      换回来那一下愣多久记在 lag 里，下次多走这么多再收 */
  steer(d, t) {
    const r = this.v.playbackRate, kind = this.player.kind;
    if (this.lagOf !== kind) { this.lagOf = kind; this.learn = false; this.lag = !apple ? 0 : kind === "file" ? 0.5 : navigator.maxTouchPoints ? 0.09 : 0.3; }
    if (r !== 1) { if (r > 1 ? d >= this.lag : d <= this.lag) { this.rate(1); this.turned = t; this.learn = true; } return; }
    if (t - this.turned < 1200) return;
    if (this.learn) { this.learn = false; if (this.jumped < this.turned && Math.abs(d) < 0.8) this.lag = Math.max(0, Math.min(0.7, this.lag - d)); }
    if (Math.abs(d) > (apple ? Math.max(0.12, this.lag / 3) : 0.04)) this.rate(1 - Math.sign(d) * (Math.abs(d - this.lag) > 0.6 ? 0.2 : 0.1));
  }
  /* ── 加入、退出 ── */
  join() { // 点了这个按钮就有了「人点过」，声音也能打开
    const v = this.v, alone = this.st.here <= 1 && !this.st.peers; this.on = true; this.no = false; this.fresh = true; if (v.muted) { this.me(); v.muted = false; }
    if (alone) { this.waiting = true; this.pause(); }
    else if (v.paused && !this.player.shown) { this.me(); v.play().catch(() => {}); } // 有的 App 不许自己放起来，还停在「点一下播放」：趁这一下点击放起来，不然一直停着跟不上
    this.say({ t: "join", pos: v.currentTime, playing: !alone && !v.paused }); this.st = { ...this.st, in: false }; this.draw();
  }
  quit() { this.say({ t: "leave" }); this.on = this.waiting = false; this.no = true; this.rate(1); if (this.v.paused) this.play(); this.draw(); }
  draw() {
    const s = this.st, quiet = (t, f) => el("button", { className: "plain", type: "button", onclick: f }, t), btn = (t, f) => el("button", { className: "btn", type: "button", onclick: f }, t); if (!s) return;
    const key = JSON.stringify([this.on, s.in, s.here, s.peers, s.waiting > 0, s.slow, this.waiting, this.note, this.no]); if (key === this.drawn) return; this.drawn = key; this.box.hidden = false;
    this.invite?.remove(); this.invite = null; let say, more = "", acts = [];
    if (this.on && this.waiting) { const c = quiet(T("复制链接", "Copy link"), () => copy(location.href.replace(/\/s\/web[^#]*/, "/s/"), c)); say = H("等人来", "Waiting for company"); more = T("把这条链接发给对方。对方点开、按「一起看」，两边就同时开始。", "Send this same link. When they open it and tap Watch together, you both start at once."); acts = [c, quiet(T("不等了", "Never mind"), () => this.quit())]; }
    else if (this.on && s.peers > 1) { say = T(`${s.peers} 个人在一起看`, `${s.peers} watching together`); more = s.waiting ? (s.slow ? T("你这边在加载，大家等你一下。", "Yours is loading. They're waiting for you.") : T("对方在加载，等一下。", "Waiting while theirs loads.")) : this.note || T("谁暂停、跳转，大家都跟着。", "Pause or jump, and everyone follows."); acts = [quiet(T("退出一起看", "Stop watching together"), () => this.quit())]; }
    else if (this.on) { say = this.note || T("现在只有你一个人", "It's just you now"); more = T("对方回来会自动跟上。", "They'll catch up if they come back."); acts = [quiet(T("退出一起看", "Stop watching together"), () => this.quit())]; }
    else if (s.peers > 0) {
      say = T("有人在等你一起看", "Someone wants to watch with you"); acts = [btn(T("一起看", "Watch together"), () => this.join())];
      if (!this.no) this.screen.append(this.invite = el("div", { className: "invite" }, el("p", {}, H("有人在等你一起看", "Someone wants to watch with you")), el("div", { className: "row" }, btn(T("一起看", "Watch together"), () => this.join()), quiet(T("我自己看", "Watch on my own"), () => { this.no = true; this.draw(); }))));
    } else if (s.here > 1) { say = T("还有一个人也开着这部片", "Someone else has this film open"); acts = [btn(T("邀对方一起看", "Watch together"), () => this.join())]; }
    else { say = T("约个人一起看？", "Watch with someone?"); more = T("两边同时放，一起暂停、一起跳。", "Play, pause and jump at the same moment."); acts = [quiet(T("一起看", "Watch together"), () => this.join())]; }
    this.box.replaceChildren(el("div", {}, el("b", {}, say), more && el("span", {}, more)), el("div", { className: "acts" }, acts));
  }
}
