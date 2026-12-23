// tg=1：和另一头（selftg.mjs 开的 Chrome）一起看，把每一步的结果报上去；网页停在这里不再往下
if (new URLSearchParams(location.search).has("tg")) await pair();
// 光看时间在走不算数：Safari 会只放声音、画面全黑，要看 pic（画面宽）、frames（真画出来的帧）、tracks（画面 + 声音）
// 网页自测：出画面 → 放 4 秒 → 跳三次 → 掐断连接再跳 → 汇报，换下一条
const wait = (ms) => new Promise((r) => setTimeout(r, ms)), n = new URLSearchParams(location.search).get("self"), o = { n, ua: navigator.userAgent.replace(/.*(Version|Firefox|Chrome)/, "$1").slice(0, 40), sw: !!navigator.serviceWorker };
const send = () => fetch("/_self/report", { method: "POST", body: JSON.stringify(o) });
addEventListener("error", (e) => { o.jserr = e.message; }); addEventListener("unhandledrejection", (e) => { o.rej = String(e.reason); });
const buf = () => { const b = window.hz?.player?.v.buffered; return b ? Array.from({ length: b.length }, (_, i) => [b.start(i).toFixed(2), b.end(i).toFixed(2)].join("-")).join(",") : ""; }, t0 = performance.now(); o.trace = [];
const every = setInterval(() => { const v = window.hz?.player?.v; if (v && o.trace.length < 14) o.trace.push([Math.round(performance.now() - t0), +v.currentTime.toFixed(2), v.readyState, v.paused ? "p" : "", buf()].join(" ")); }, 700);
for (let i = 0; i < 400 && !(window.hz?.player?.v.currentTime > 0.3); i++) await wait(100);
const { player: p, link } = window.hz, v = p.v, S = () => ({ kind: p.kind, ct: v.currentTime, rs: v.readyState, sk: v.seeking, p: v.paused, muted: v.muted, msg: p.msg.textContent, pic: v.videoWidth, frames: v.getVideoPlaybackQuality?.().totalVideoFrames, tracks: [v.videoTracks?.length, v.audioTracks?.length].join("+"), ve: v.error?.message, dur: v.duration });
{ const t = performance.getEntriesByType("navigation")[0]; o.nav = [t.responseEnd, t.domInteractive, t0].map(Math.round); } // 网页本身到得慢，不能算在连接头上
Object.assign(o, { marks: link.marks, s0: S() });
if (v.currentTime > 0.3) {
  const c = v.currentTime; await wait(4000); o.walked = +(v.currentTime - c).toFixed(1); for (let i = 0; i < 300 && p.growing; i++) await wait(100);
  const seek = async (s) => { const t = performance.now(); v.currentTime = s; while (performance.now() - t < 15000) { await wait(20); if (!v.seeking && v.readyState >= 3 && Math.abs(v.currentTime - s) < 25) return Math.round(performance.now() - t); } return S(); };
  o.seeks = []; for (const s of [90, 20, 200]) { o.seeks.push(await seek(s)); await wait(1200); }
  o.subs = v.textTracks[0]?.cues?.length ?? null; link.pc.close(); await wait(5000); o.redos = link.redos; o.after = await seek(300); await wait(1500); o.end = S();
}
clearInterval(every); Object.assign(o, { fell: p.fell, ctl: !!navigator.serviceWorker?.controller, reg: await navigator.serviceWorker?.getRegistration("/s/").then((r) => [r?.active?.state, r?.waiting?.state, r?.installing?.state].join()).catch(String) }); await send(); const next = await (await fetch(`/_self/next?n=${n}`)).text(); location.href = next || "about:blank";

async function pair() {
  const wait = (ms) => new Promise((r) => setTimeout(r, ms)), pg = Math.round(performance.timeOrigin) % 1e6; let rig;
  const say = async (x) => { const r = await (await fetch("/_self/report", { method: "POST", body: "TG " + JSON.stringify({ pg, ...x }) })).text(); if ((rig ??= r) !== r) location.href = "about:blank"; }; // 环境重开过了：这一页是上一轮的，别再占着机器
  for (let i = 0; i < 400 && !(window.hz?.tg?.st && hz.player.v.currentTime > 0.3); i++) await wait(100);
  const { tg, player: { v } } = window.hz; tg.join(); await wait(500); await say({ step: "等人", kind: hz.player.kind, fell: hz.player.fell, paused: v.paused, muted: v.muted });
  for (let i = 0; i < 300 && !(tg.st.peers > 1); i++) await wait(100);
  let last = "", n = 0; const log = [];
  setInterval(() => { if (tg.st.playing && !tg.st.waiting && !v.paused && !v.seeking) log.push(Math.abs(tg.drift || 0) * 1000); const k = [tg.st.did, tg.st.playing, v.paused, tg.st.peers, Math.round(tg.st.pos)].join(); if (k !== last) { last = k; say({ at: Math.round(performance.timeOrigin + performance.now()), did: tg.st.did, me: tg.st.me, playing: tg.st.playing, paused: v.paused, ct: +v.currentTime.toFixed(2), peers: tg.st.peers, note: tg.note }); } if (++n % 50 === 0) { log.sort((a, b) => a - b); say({ kind: hz.player.kind, pic: v.videoWidth, drift: Math.round(log[log.length >> 1]), p95: Math.round(log[Math.floor(log.length * 0.95)]), ct: +v.currentTime.toFixed(2) }); log.length = 0; } }, 100);
  await wait(22000); v.pause(); await wait(2500); await v.play(); await wait(3000); v.currentTime = 150; await new Promise(() => {});
}
