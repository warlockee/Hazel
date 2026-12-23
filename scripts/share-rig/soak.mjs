// 长时间放：断线几次、停住多久。CHANGE=1：每 4 秒报一次「网络变了」（Chrome 估的网速一波动就报，网络其实没换）
import fs from "node:fs"; import { browser, sleep } from "./cdp.mjs";
const [, , rig, host, port, site, name, secs = "120"] = process.argv, R = JSON.parse(fs.readFileSync(rig, "utf8")), B = await browser(+port, host), api = site.replace(/\d+$/, (p) => +p + 2);
const call = async (p, tok, body) => (await fetch(api + "/api/edge/request", { method: "POST", headers: {}, body: JSON.stringify({ method: "POST", path: p, body: Buffer.from(JSON.stringify(body)).toString("base64") }) })).json();
const tm = (await call("/api/account/loginByPassword", "", { username: "x", password: R.member })).data.token, l = (await (await fetch(`${api}/k/${tm}/share/new?video=${R.films[process.env.FILM || "a"]}&days=1`)).json()).data.link.replace("https://hazel.direct", site);
const p = await B.page(l); if (!(await p.until("hz.player?.v.currentTime>0.3&&!hz.player.v.paused", 30000))) { console.log(name, "没放起来"); process.exit(1); }
if (process.env.CHANGE) await p.eval("setInterval(()=>navigator.connection.dispatchEvent(new Event('change')),4000);0");
const r = await p.eval(`new Promise(r=>{const v=hz.player.v;let l=performance.now(),s=0,n=0,c=v.currentTime;const i=setInterval(()=>{const t=performance.now();if(v.currentTime!==c){if(t-l>400){s+=t-l;n++}l=t;c=v.currentTime}},50);setTimeout(()=>{clearInterval(i);r({redos:hz.link.redos,stalls:n,stopped:Math.round(s),mb:Math.round(hz.link.bytes/1e6),at:Math.round(v.currentTime)})},${secs}000)})`);
console.log(`${name}：放 ${secs} 秒，重连 ${r.redos} 次，停 ${r.stalls} 回共 ${r.stopped}ms，收 ${r.mb}MB，放到 ${r.at} 秒`); process.exit(0);
