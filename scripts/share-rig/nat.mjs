// 在「看的人」那个容器里跑：开三次，连得上几次、多久。SWITCH=1：看着看着换网络（见 nat.sh）
import fs from "node:fs";
import { browser, med, sleep } from "./cdp.mjs";
const b = await browser(9300), links = JSON.parse(fs.readFileSync("/x/links", "utf8")), UP = "hz.player?.v.currentTime>0.1&&!hz.player.v.paused";
if (process.env.SWITCH) {
  const p = await b.page(links[0]); await p.until(UP, 25000); await sleep(5000); const out = [];
  for (const k of [1, 2]) {
    await p.eval("window.gap=0;{const v=hz.player.v;let l=performance.now();window.G??=(setInterval(()=>{const n=performance.now();if(window.ct!==v.currentTime){window.ct=v.currentTime;l=n}window.gap=Math.max(window.gap,n-l)},50))};0");
    const n = await p.eval("hz.link.redos"); fs.writeFileSync("/tmp/go" + k, ""); await p.until(`hz.link.redos>${n}&&!hz.link.busy`, 40000); await sleep(3000);
    const s = await p.eval(`new Promise(r=>{const v=hz.player.v,t=performance.now(),f=(n,m)=>Math.abs(m.mediaTime-${k * 200})<11?r(Math.round(performance.now()-t)):v.requestVideoFrameCallback(f);v.requestVideoFrameCallback(f);v.currentTime=${k * 200};setTimeout(()=>r(-1),15000)})`);
    out.push(`第 ${k} 次换：画面最长停 ${Math.round(await p.eval("window.gap"))}ms，之后跳转 ${s}ms`); await sleep(4000);
  }
  console.log(out.join("；")); process.exit(0);
}
let ok = 0, ms = [], why = "";
for (let i = 0; i < 3; i++) { const p = await b.page(links[i]); if (await p.until(UP, 26000)) { ok++; ms.push(await p.eval("hz.link.marks.picture")); } else why = await p.eval("hz.player.msg.textContent"); await p.close(); await sleep(300); }
console.log(`${ok}/3  ${ok ? "出画面 " + med(ms) + "ms" : why}`); process.exit(0);
