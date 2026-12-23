// 网页自测：出画面 → 放 4 秒 → 跳三次 → 掐断连接再跳 → 汇报，换下一条
const wait = (ms) => new Promise((r) => setTimeout(r, ms)), n = new URLSearchParams(location.search).get("self"), o = { n, ua: navigator.userAgent.replace(/.*(Version|Firefox|Chrome)/, "$1").slice(0, 40), sw: !!navigator.serviceWorker };
const send = () => fetch("/_self/report", { method: "POST", body: JSON.stringify(o) });
addEventListener("error", (e) => { o.jserr = e.message; }); addEventListener("unhandledrejection", (e) => { o.rej = String(e.reason); });
const buf = () => { const b = window.hz?.player?.v.buffered; return b ? Array.from({ length: b.length }, (_, i) => [b.start(i).toFixed(2), b.end(i).toFixed(2)].join("-")).join(",") : ""; }, t0 = performance.now(); o.trace = [];
const every = setInterval(() => { const v = window.hz?.player?.v; if (v && o.trace.length < 14) o.trace.push([Math.round(performance.now() - t0), +v.currentTime.toFixed(2), v.readyState, v.paused ? "p" : "", buf()].join(" ")); }, 700);
for (let i = 0; i < 400 && !(window.hz?.player?.v.currentTime > 0.3); i++) await wait(100);
const { player: p, link } = window.hz, v = p.v, S = () => ({ kind: p.kind, ct: v.currentTime, rs: v.readyState, sk: v.seeking, p: v.paused, muted: v.muted, msg: p.msg.textContent, ve: v.error?.message, dur: v.duration });
Object.assign(o, { marks: link.marks, s0: S() });
if (v.currentTime > 0.3) {
  const c = v.currentTime; await wait(4000); o.walked = +(v.currentTime - c).toFixed(1); for (let i = 0; i < 300 && p.growing; i++) await wait(100);
  const seek = async (s) => { const t = performance.now(); v.currentTime = s; while (performance.now() - t < 15000) { await wait(20); if (!v.seeking && v.readyState >= 3 && Math.abs(v.currentTime - s) < 12) return Math.round(performance.now() - t); } return S(); };
  o.seeks = []; for (const s of [90, 20, 200]) { o.seeks.push(await seek(s)); await wait(1200); }
  o.subs = v.textTracks[0]?.cues?.length ?? null; link.pc.close(); await wait(5000); o.redos = link.redos; o.after = await seek(300); await wait(1500); o.end = S();
}
clearInterval(every); Object.assign(o, { fell: p.fell, ctl: !!navigator.serviceWorker?.controller, reg: await navigator.serviceWorker?.getRegistration("/s/").then((r) => [r?.active?.state, r?.waiting?.state, r?.installing?.state].join()).catch(String) }); await send(); const next = await (await fetch(`/_self/next?n=${n}`)).text(); if (next) location.href = next;
