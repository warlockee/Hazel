// 连着跳很多次：每次多久出画面；超过 2 秒的，把那几秒里请求和数据的来去打出来。FILM=a|b，NOSW=1 走切片
import fs from "node:fs"; import { browser, med, pct, sleep } from "./cdp.mjs";
const [, , file, port] = process.argv, R = JSON.parse(fs.readFileSync(file, "utf8")), B = await browser(+port), N = +(process.env.N || 60);
const call = async (p, tok, body) => (await fetch(R.api + "/api/edge/request", { method: "POST", headers: {}, body: JSON.stringify({ method: "POST", path: p, body: Buffer.from(JSON.stringify(body)).toString("base64") }) })).json();
const tm = (await call("/api/account/loginByPassword", "", { username: "x", password: R.member })).data.token, l = (await (await fetch(`${R.api}/k/${tm}/share/new?video=${R.films[process.env.FILM || "b"]}&days=1`)).json()).data.link.replace("https://hazel.direct", R.site);
const p = process.env.NOSW ? await B.page("about:blank", `Object.defineProperty(Navigator.prototype,"serviceWorker",{get:()=>undefined})`, l) : await B.page(l);
await p.until("hz.player?.v.currentTime>0.3", 20000); await p.until("!hz.player.growing", 60000);
await p.eval(`{const L=hz.link,r=L.request.bind(L);window.LOG=[];const now=()=>Math.round(performance.now()-(window.T0||0));L.request=(o,c,f)=>{const n=(o.path||"").split("/").pop().slice(0,24)+" "+(o.range||"");LOG.push(now()+" 要 "+n);let g=0,b=0;const q=r(o,c,x=>{if(x.chunk){b+=x.chunk.byteLength;if(!g++)LOG.push(now()+" 开始 "+n)}if(x.end||x.fail)LOG.push(now()+(x.end?" 完 ":" 坏 ")+n+" "+(b/1e6).toFixed(1)+"MB");f(x)});return{more:q.more,abort(){LOG.push(now()+" 不要 "+n+" 已收"+(b/1e6).toFixed(1));q.abort()}}};0}`);
const dur = await p.eval("hz.player.v.duration"), ms = []; let bad = 0;
for (let i = 0; i < N; i++) {
  const to = Math.random() * (dur - 20) + 2, r = await p.eval(`new Promise(r=>{const v=hz.player.v;T0=performance.now();LOG.length=0;const b0=hz.link.bytes,by=[];v.currentTime=${to};let k=0;const i=setInterval(()=>{if(++k%25===0)by.push(((hz.link.bytes-b0)/1e6).toFixed(1));const t=performance.now()-T0;if((!v.seeking&&v.readyState>=3)||t>15000){clearInterval(i);r({ms:Math.round(t),log:t>2000?LOG.slice(0,14):0,by,red:hz.link.redos,reqs:hz.link.reqs.size})}},20)})`);
  ms.push(r.ms); if (r.log && bad++ < 4) console.log("慢", to.toFixed(0), JSON.stringify(r)); await sleep(200 + Math.random() * 1500);
}
console.log(`${process.env.FILM || "b"}${process.env.NOSW ? " 切片" : ""}：${N} 次跳转，中位 ${Math.round(med(ms))}ms，95% ${Math.round(pct(ms, 0.95))}ms，最慢 ${Math.max(...ms)}ms，超过 2 秒 ${ms.filter((x) => x > 2000).length} 次`); process.exit(0);
