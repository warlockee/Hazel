// 浏览器和家里那台服务器的直连：WebRTC 一条数据通道。牵线服务只递一次连接信息，双方用链接里的密钥互相签名，它改不了。
// 协议见 net/cmd/hazel-net/web/web.go。换网络、断线时在后台重新打通，没收完的从断的那个字节接着要，播放器不知道断过。
import { SIGNAL, STUN } from "./share-config.js";

const enc = new TextEncoder(), hex = (b) => Array.from(new Uint8Array(b), (x) => x.toString(16).padStart(2, "0")).join("");
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
export const normCode = (c) => String(c || "").toUpperCase().replace(/[^0-9A-Z]/g, "").replace(/O/g, "0").replace(/[IL]/g, "1");
export const codeId = async (code) => hex(await crypto.subtle.digest("SHA-1", enc.encode(normCode(code)))).slice(0, 8);
const err = (m) => Object.assign(new Error(m), { link: true });

export class Link {
  /** fp 服务器指纹的前 10 位；id：s:<分享编号> 或 c:<连接码编号>；secret：分享密钥或连接码；lang：错误说明用什么语言；together：要不要「一起看」那条通道 */
  constructor({ fp, id, secret, lang, together = false }) { Object.assign(this, { fp, id, secret, lang, together, reqs: new Map(), next: 1, bytes: 0, redos: 0, sid: hex(crypto.getRandomValues(new Uint8Array(16))), marks: {} }); }
  mark(k) { this.marks[k] ??= Math.round(performance.now()); }
  async sign(...p) {
    this.key ??= crypto.subtle.importKey("raw", enc.encode(this.secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
    return hex(await crypto.subtle.sign("HMAC", await this.key, enc.encode(p.join("\n"))));
  }
  /** 一个口子：一条 WebRTC 连接和它的通道 */
  hole() {
    const pc = new RTCPeerConnection({ iceServers: STUN.map((s) => ({ urls: "stun:" + s })) }), ch = pc.createDataChannel("http"), sy = this.together ? pc.createDataChannel("sync") : null, st = sy && pc.createDataChannel("state", { ordered: false }), h = { pc, ch, sy, st, early: [], srflx: [] };
    ch.binaryType = "arraybuffer"; for (const c of [sy, st]) if (c) c.onmessage = (e) => h.early.push(e); // 网页还没准备好就到的，先留着
    h.up = new Promise((ok, no) => {
      ch.onopen = () => ok(h);
      pc.onconnectionstatechange = () => { if (pc.connectionState === "failed") no(err("unreachable")); };
    });
    h.up.catch(() => {});
    h.gathered = new Promise((r) => { // 外网地址探到就走，不等齐
      let t; setTimeout(r, 1500);
      pc.onicecandidate = (e) => { if (!e.candidate) return r(); if (e.candidate.type === "srflx") { h.srflx.push(e.candidate); clearTimeout(t); t = setTimeout(r, 60); } };
    });
    return h;
  }
  async offer(hs, knock) {
    const o = { id: this.id, sid: this.sid, sdps: hs.map((h) => h.pc.localDescription.sdp), knock, why: this.lost || "" }; // why：这次为什么重连，服务器记一笔
    o.mac = await this.sign("hazel-web/1", this.fp, o.id, o.sid, o.knock, ...o.sdps);
    const body = JSON.stringify(o), ask = async (u, wait) => { await sleep(wait); if (a) return; return (await fetch(`${u}?s=${this.fp}`, { method: "POST", signal: AbortSignal.timeout(9000), body })).json(); };
    let a; // 两秒半没回音，另一条路也问一遍，谁先回听谁的
    try { a = await Promise.any(SIGNAL.map((u, i) => ask(u, i * 2500))); }
    catch { throw err(navigator.onLine === false ? "nonet" : "signal"); }
    if (a.err) throw err(a.err);
    if (a.mac !== await this.sign("hazel-web-answer/1", o.mac, ...a.sdps)) throw err("denied");
    this.mark("answered");
    await Promise.all(hs.map((h, i) => h.pc.setRemoteDescription({ type: "answer", sdp: a.sdps[i] })));
  }
  async open() {
    if (!window.RTCPeerConnection || !crypto.subtle) throw err("browser");
    const first = this.hole(), holes = [first];
    await first.pc.setLocalDescription(); await first.gathered; this.mark("gathered");
    // 网刚断、还没恢复：上次探得到外网地址，这次探不到，这一回多半注定不通，别守满 18 秒，马上再来。
    // 也可能是换到了一个探不了的网：连着几回都这样就照常试，只是少等一会儿
    const blind = this.seen && !first.srflx.length;
    if (first.srflx.length) { this.seen = true; this.blind = 0; } else if (blind && (this.blind = (this.blind || 0) + 1) < 5) { first.pc.close(); throw err("unreachable"); }
    // 两家探测服务器看到的端口不一样 = 路由器给每个目的地换端口：一个口子撞不上，要多开几十个。
    // Safari 不肯说是哪个口子（relatedPort 是 0），看不准就先正常连，一会儿没通再开
    const by = new Map();
    for (const c of first.srflx) { const k = c.relatedPort + "/" + String(c.address).includes(":"); by.set(k, (by.get(k) || new Set()).add(c.port)); }
    const many = [...by.values()].some((s) => s.size > 1), sure = many && first.srflx.every((c) => c.relatedPort > 9);
    const v4 = first.srflx.find((c) => !String(c.address).includes(":"))?.address || "";
    const more = async () => {
      const hs = Array.from({ length: 48 }, () => this.hole()); holes.push(...hs);
      await Promise.all(hs.map((h) => h.pc.setLocalDescription())); await sleep(120);
      await this.offer(hs, v4); return Promise.any(hs.map((h) => h.up));
    };
    const tries = [this.offer([first], "").then(() => first.up)];
    if (many) tries.push((async () => { if (!sure) await sleep(1000); return first.pc.connectionState === "connected" ? first.up : more(); })());
    let win;
    try {
      win = await Promise.race([Promise.any(tries).catch((e) => { throw e.errors.find((x) => x.link && x.message !== "unreachable") || err("unreachable"); }), sleep(blind ? 6000 : 18000).then(() => { throw err("unreachable"); })]);
    } catch (e) { for (const h of holes) h.pc.close(); throw e; }
    for (const h of holes) if (h !== win) h.pc.close();
    const { pc, ch } = win; this.pc = pc; this.ch = ch; this.heard = performance.now();
    ch.onmessage = (m) => { if (this.ch === ch) this.recv(m.data); }; // 旧连接迟到的不要
    ch.onclose = () => { if (this.ch === ch) this.redo("closed"); };
    pc.onconnectionstatechange = () => { if (this.pc === pc && pc.connectionState === "failed") this.redo("failed"); };
    if (win.sy) { this.sync = win; this.onsync?.(win); } // 一起看走的那两条
    this.mark("open");
  }
  /** 第一次连：跨洋的网时不时断一小会儿，多试几次再说连不上。again(第几次)：正要再试 */
  async start(again) {
    for (let n = 1; ; n++) try { return await this.open(); } catch (e) { if (n >= 4 || !["signal", "unreachable", "nonet", "offline"].includes(e.message)) throw e; again?.(n); await sleep(n * 700); }
  }
  /** 第一次连上以后叫一次：盯着断线和换网络 */
  watch() {
    const again = (why) => this.redo(why); addEventListener("online", () => again("online"));
    // Chrome 估的网速一变也报 change，网络其实没换（安卓上放着放着就来一次）：种类变了才直接重连，不然问一声，一秒多没回音再连
    const net = navigator.connection; let kind = net?.type;
    net?.addEventListener?.("change", () => { if (net.type !== kind) { kind = net.type; return again("net"); } const t = performance.now(); this.ping(); setTimeout(() => this.heard < t && again("change"), 1200); });
    addEventListener("pagehide", () => this.pc?.close());
    addEventListener("pageshow", (e) => { if (e.persisted) again("back"); });
    document.addEventListener("visibilitychange", () => { if (!document.hidden) { this.heard = Math.max(this.heard, performance.now() - 1200); this.ping(); } });
    setInterval(() => this.ping(), 1000);
    let beat = performance.now();
    setInterval(() => { // 一秒问一次，两秒半没回音就是断了。网页自己卡住过的不算：回音早到了，还排着队没轮到收
      const t = performance.now(); if (t - beat > 1000) this.heard = Math.max(this.heard, t - 1200); beat = t;
      if (!document.hidden && !this.busy && t - this.heard > (this.calm?.() ? 5000 : 2500)) again("silent"); // 手里还有十几秒没放的就多等等：远路丢了包，过一会儿自己会续上，重连反而更慢
    }, 250);
  }
  ping() { this.send({ ping: Math.round(performance.now()) || 1 }); }
  async redo(why) {
    if (this.busy || this.dead) return;
    this.busy = true; this.lost = why; this.redos++; const old = this.pc;
    for (let n = 0; ; n++) {
      try { await this.open(); break; }
      catch (e) {
        if (["expired", "denied", "busy"].includes(e.message) && n > (e.message === "busy" ? 5 : 0)) { this.busy = false; this.dead = true; for (const [, q] of this.reqs) q.f({ fail: true }); this.reqs.clear(); return this.ondead?.(e); }
        this.onlost?.(e, n); await sleep(Math.min(3000, 300 * 2 ** n));
      }
    }
    old?.close();
    for (const [id, q] of this.reqs) { // 接着要
      if (q.o.method === "POST") { this.reqs.delete(id); q.f({ fail: true }); continue; } // 不知道那头收到没有，不能重发
      if (q.to < 0) { q.got = 0; this.send({ id, ...q.o, credit: q.credit }); continue; } // 连开头都没收到：原样再要一次
      const from = q.from + q.got;
      if (from > q.to) { this.reqs.delete(id); q.f({ end: true }); continue; }
      q.resumed = true; this.send({ id, ...q.o, range: `bytes=${from}-${q.to}`, credit: Math.max(1, q.credit - q.got) });
    }
    this.busy = false; this.onback?.();
  }
  recv(d) {
    this.heard = performance.now();
    if (typeof d === "string") {
      const m = JSON.parse(d), q = this.reqs.get(m.id); if (!q) return;
      if (m.headers?.["X-Broken"]) { this.reqs.delete(m.id); return q.f({ fail: true }); }
      if (q.resumed) { if (m.status !== 206) { this.reqs.delete(m.id); this.send({ id: m.id, abort: true }); q.f({ fail: true }); } return; }
      const r = /^bytes (\d+)-(\d+)/.exec(m.headers?.["Content-Range"] || ""), n = m.headers?.["Content-Length"];
      if (r) { q.from = +r[1]; q.to = +r[2]; } else if (n) { q.from = 0; q.to = +n - 1; }
      return q.f({ status: m.status, headers: m.headers || {} });
    }
    this.bytes += d.byteLength;
    const id = new DataView(d).getUint32(0), q = this.reqs.get(id); if (!q) return;
    if (d.byteLength === 4) { this.reqs.delete(id); q.f({ end: true }); } else { q.got += d.byteLength - 4; q.f({ chunk: d.slice(4) }); }
  }
  send(o) { if (this.ch?.readyState === "open") try { this.ch.send(JSON.stringify(o)); } catch {} }
  /** f 依次收到 {status, headers}、若干 {chunk}、{end} 或 {fail}；返回 { more(n), abort() } */
  request(o, credit, f) {
    const id = this.next++; o = { lang: this.lang, ...o };
    if (this.dead) { queueMicrotask(() => f({ fail: true })); return { more() {}, abort() {} }; }
    this.reqs.set(id, { o, credit, f, from: 0, to: -1, got: 0 });
    if (!this.busy) this.send({ id, ...o, credit });
    return {
      more: (n) => { const q = this.reqs.get(id); if (!q) return; q.credit += n; if (!this.busy) this.send({ id, credit: n }); },
      abort: () => { if (this.reqs.delete(id) && !this.busy) this.send({ id, abort: true }); },
    };
  }
  /** 整个收下来 */
  fetch(path, o = {}, box = {}) {
    return new Promise((ok, no) => {
      const b = []; let head;
      box.req = this.request({ path, ...o }, 256 << 20, (x) => {
        if (x.chunk) { if (!box.onchunk?.(x.chunk, head)) b.push(x.chunk); } else if (x.status) head = x; else if (x.fail) no(err("lost")); else ok({ ...head, blob: new Blob(b, { type: head?.headers["Content-Type"] || "" }) });
      });
    });
  }
  /** 服务器的接口：{status, msg, data}；失败就抛出它说的原因 */
  async json(path, body) {
    const r = await this.fetch(path, body === undefined ? {} : { method: "POST", body: JSON.stringify(body) });
    const j = JSON.parse(await r.blob.text() || "{}");
    if (j.status !== undefined && j.status !== 1) throw Object.assign(new Error(j.msg || "error"), { said: true });
    return j.status === undefined ? j : j.data;
  }
}
