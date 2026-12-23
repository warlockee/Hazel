// 一起看的时候连着跳很多次：多久两边都放起来、对得上；慢的把两边的来龙去脉打出来
import fs from "node:fs"; import { browser, med, pct, sleep } from "./cdp.mjs";
const [, , file, port] = process.argv, R = JSON.parse(fs.readFileSync(file, "utf8")), B = await browser(+port), N = +(process.env.N || 40);
const call = async (p, tok, body) => (await fetch(R.api + "/api/edge/request", { method: "POST", headers: {}, body: JSON.stringify({ method: "POST", path: p, body: Buffer.from(JSON.stringify(body)).toString("base64") }) })).json();
const tm = (await call("/api/account/loginByPassword", "", { username: "x", password: R.member })).data.token, l = (await (await fetch(`${R.api}/k/${tm}/share/new?video=${R.films[process.env.FILM || "b"]}&days=1`)).json()).data.link.replace("https://hazel.direct", R.site);
const open = async () => { const p = await B.page(l); await p.until("hz.player?.v.currentTime>0.3&&hz.tg?.st", 20000); await p.until("!hz.player.growing", 60000);
  await p.eval(`{window.LOG=[];const n=()=>Math.round(performance.timeOrigin+performance.now()-(window.T0||0)),v=hz.player.v,t=hz.tg,s0=t.say.bind(t),g0=t.go.bind(t),h0=t.hear.bind(t);t.say=o=>{if(o.t!=="ping")LOG.push(n()+" 说 "+o.t+" "+(o.pos??"").toString().slice(0,6));s0(o)};t.go=x=>{LOG.push(n()+" 跳 "+x.toFixed(1));g0(x)};t.hear=m=>{if(m.t==="state")LOG.push(n()+" 听 "+m.did+" pos"+m.pos.toFixed(1)+" "+(m.playing?"放":"停")+" 等"+m.waiting+(m.slow?"我":""));h0(m)};const L=hz.link,r=L.request.bind(L);L.request=(o,c,f)=>{const p=(o.path||"").split("/").pop().slice(0,14)+" "+(o.range||"");LOG.push(n()+" 要 "+p);const q=r(o,c,f);return{more:q.more,abort(){LOG.push(n()+" 不要 "+p);q.abort()}}};for(const e of["seeking","seeked","waiting","playing","pause"])v.addEventListener(e,()=>LOG.push(n()+" "+e+" "+v.currentTime.toFixed(1)))};0`); return p; };
const a = await open(); await a.eval("hz.tg.join();0"); const b = await open(); await b.eval("hz.tg.join();0"); await a.until("hz.tg.st.peers>1&&!hz.player.v.paused", 9000); await sleep(3000);
const dur = await a.eval("hz.player.v.duration"), ms = []; let bad = 0;
for (let i = 0; i < N; i++) {
  const [x, y] = i % 2 ? [a, b] : [b, a], to = Math.random() * (dur - 30) + 2, t0 = Date.now();
  await Promise.all([a, b].map((p) => p.eval(`T0=${t0};LOG.length=0;0`))); await x.eval(`hz.player.v.currentTime=${to};0`); await sleep(250);
  let ok = 0; while (Date.now() - t0 < 15000) { const [p, q] = await Promise.all([a, b].map((z) => z.eval("[hz.player.v.currentTime,hz.player.v.paused||hz.player.v.seeking||hz.player.v.readyState<3||hz.tg.st.waiting>0]"))); if (!p[1] && !q[1] && Math.abs(p[0] - q[0]) < 0.3 && Math.abs(p[0] - to) < 25) { ok = Date.now() - t0; break; } await sleep(40); }
  ms.push(ok || 15000); if (!ok || ok > 2500) if (bad++ < 3) { console.log("慢", to.toFixed(0), ok, i % 2 ? "a 跳" : "b 跳"); for (const [n, z] of [["a", a], ["b", b]]) console.log("  " + n, (await z.eval("LOG.slice(0,34)")).join(" | ")); }
  await sleep(500 + Math.random() * 1500);
}
console.log(`${process.env.FILM || "b"} 一起看：${N} 次跳转，中位 ${Math.round(med(ms))}ms，95% ${Math.round(pct(ms, 0.95))}ms，最慢 ${Math.max(...ms)}ms，超过 2.5 秒 ${ms.filter((x) => x > 2500).length} 次`); process.exit(0);
