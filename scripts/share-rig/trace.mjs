// 切片的片子跳转时，每个请求什么时候发、什么时候收到第一个字节、什么时候收完
import fs from "node:fs"; import { browser, sleep } from "./cdp.mjs";
const [, , file, port] = process.argv, R = JSON.parse(fs.readFileSync(file, "utf8")), B = await browser(+port);
const call = async (p, tok, body) => (await fetch(R.api + "/api/edge/request", { method: "POST", headers: tok ? { Authorization: `Bearer ${tok}` } : {}, body: JSON.stringify({ method: "POST", path: p, body: Buffer.from(JSON.stringify(body)).toString("base64") }) })).json();
const tm = (await call("/api/account/loginByPassword", "", { username: "x", password: R.member })).data.token, l = (await (await fetch(`${R.api}/k/${tm}/share/new?video=${R.films.b}&days=1`)).json()).data.link.replace("https://get.hazel.direct", R.site);
const p = await B.page(l); await p.until("hz.player?.v.currentTime>0.3", 20000); await p.until("!hz.player.growing", 60000);
await p.eval(`{const L=hz.link,r=L.request.bind(L);window.T0=0;window.log=[];const now=()=>Math.round(performance.now()-T0);L.request=(o,c,f)=>{const n=(o.path||"").split("/").pop();log.push(now()+" 要 "+n);let g=0,b=0;const q=r(o,c,x=>{if(x.chunk){b+=x.chunk.byteLength;if(!g++)log.push(now()+" 开始 "+n)}if(x.end)log.push(now()+" 完 "+n+" "+(b/1e6).toFixed(1)+"MB");f(x)});return{more:q.more,abort(){log.push(now()+" 不要 "+n+" 已收"+(b/1e6).toFixed(1));q.abort()}}};0}`);
for (const s of [90, 20, 200]) console.log(s, JSON.stringify(await p.eval(`new Promise(r=>{T0=performance.now();log.length=0;const v=hz.player.v;v.currentTime=${s};const i=setInterval(()=>{if(!v.seeking&&v.readyState>=3){clearInterval(i);log.push(Math.round(performance.now()-T0)+" 画面 "+v.currentTime.toFixed(1));setTimeout(()=>r(log.slice(0,16)),1200)}},10)})`)));
process.exit(0);
