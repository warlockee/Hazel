// 一个网络条件：出画面、跳转、放一阵卡不卡、能跑多快。用法见 nets.sh
import fs from "node:fs";
import { browser, med, sleep } from "./cdp.mjs";
const [, , rig, host, port, site, name, secs = "30"] = process.argv, R = JSON.parse(fs.readFileSync(rig, "utf8")), B = await browser(+port, host), api = site.replace(/\d+$/, (p) => +p + 2);
const call = async (p, tok, body) => (await fetch(api + "/api/edge/request", { method: "POST", headers: tok ? { Authorization: `Bearer ${tok}` } : {}, body: JSON.stringify({ method: body ? "POST" : "GET", path: p, body: body ? Buffer.from(JSON.stringify(body)).toString("base64") : "" }) })).json();
const tm = (await call("/api/account/loginByPassword", "", { username: "x", password: R.member })).data.token;
const share = async (t) => (await (await fetch(`${api}/k/${tm}/share/new?video=${R.films[t]}&days=1`)).json()).data.link.replace("https://get.hazel.direct", site);
const UP = "hz.player?.v.currentTime>0.1&&!hz.player.v.paused", first = [], open = [], seeks = []; let bad = 0, msg = "";
for (let i = 0; i < 4; i++) {
  const p = await B.page(await share(process.env.FILM || "a")); if (!(await p.until(UP, 30000)) || !(await p.until("!hz.player.growing", 60000))) { bad++; msg = await p.eval("hz.player.msg.textContent"); await p.close(); continue; }
  const m = await p.eval("hz.link.marks"); first.push(m.picture); open.push(m.open); await sleep(1500);
  for (const s of [363, 397, 61]) { seeks.push(await p.eval(`new Promise(r=>{const v=hz.player.v,t=performance.now(),f=(n,m)=>Math.abs(m.mediaTime-${s})<11?r(performance.now()-t):v.requestVideoFrameCallback(f);v.requestVideoFrameCallback(f);v.currentTime=${s};setTimeout(()=>r(20000),20000)})`)); await sleep(1200); }
  await p.close(); await sleep(300);
}
let stop = NaN, speed = NaN;
if (first.length) {
  const p = await B.page(await share(process.env.FILM || "a")); await p.until(UP, 30000);
  stop = await p.eval(`new Promise(r=>{const v=hz.player.v;let l=performance.now(),s=0;const f=n=>{if(n-l>200)s+=n-l;l=n;v.requestVideoFrameCallback(f)};v.requestVideoFrameCallback(f);setTimeout(()=>r(s+Math.max(0,performance.now()-l-200)),${secs}000)})`);
  speed = await p.eval(`(async()=>{hz.player.v.pause();await new Promise(f=>setTimeout(f,1500));if(!hz.player.v.currentSrc.startsWith("http"))return NaN;const t0=hz.player.v.currentSrc,r=(await fetch(t0,{headers:{range:"bytes=100000000-"}})).body.getReader();let go=true;(async()=>{while(go){const x=await r.read();if(x.done)break}r.cancel()})();await new Promise(f=>setTimeout(f,3000));const a=hz.link.bytes,t=performance.now();await new Promise(f=>setTimeout(f,7000));const v=(hz.link.bytes-a)*8/(performance.now()-t)/1000;go=false;return v})()`);
  await p.close();
}
console.log(`${name}：连上 ${Math.round(med(open))}ms 出画面 ${Math.round(med(first))}ms 跳转 ${Math.round(med(seeks))}ms（最慢 ${Math.round(Math.max(...seeks))}） 速度 ${Number(speed || 0).toFixed(1)}Mbps 放 ${secs} 秒停住 ${Math.round(stop)}ms 失败 ${bad}/4 ${msg}`);
B.close(); process.exit(0);
