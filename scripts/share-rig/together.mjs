// 一起看：两个浏览器标签页（同一台机器同一个钟，直接比画面差多少）。用法同 e2e.mjs；FILM=b 换一部
import assert from "node:assert/strict"; import fs from "node:fs";
import { browser, med, pct, sleep } from "./cdp.mjs";
const [, , file, port, out] = process.argv, R = JSON.parse(fs.readFileSync(file, "utf8")), B = await browser(+port), FILM = process.env.FILM || "a";
const call = async (p, tok, body) => (await fetch(R.api + "/api/edge/request", { method: "POST", headers: tok ? { Authorization: `Bearer ${tok}` } : {}, body: JSON.stringify({ method: "POST", path: p, body: Buffer.from(JSON.stringify(body)).toString("base64") }) })).json();
const tm = (await call("/api/account/loginByPassword", "", { username: "x", password: R.member })).data.token;
const share = async () => (await (await fetch(`${R.api}/k/${tm}/share/new?video=${R.films[FILM]}&days=1`)).json()).data.link.replace("https://hazel.direct", R.site).replace("/s/#", "/s/?lang=zh#");
const UP = "hz.player?.v.currentTime>0.3&&!hz.player.v.paused&&hz.tg?.st", link = await share(), open = async () => { const p = await B.page(link); assert.ok(await p.until(UP, 30000), "没放起来"); await p.until("!hz.player.growing", 60000);
  await p.eval("{window.F=[];const v=hz.player.v,f=(n,m)=>{F.push([performance.timeOrigin+(m.expectedDisplayTime||n),m.mediaTime]);v.requestVideoFrameCallback(f)};v.requestVideoFrameCallback(f)};0"); return p; };
const press = (p, t) => p.eval(`{const b=[...document.querySelectorAll(".together button,.invite button")].find(b=>b.textContent.includes(${JSON.stringify(t)}));if(!b)throw new Error("没有按钮 ${t}："+document.querySelector(".together").innerText);b.click()}`), sees = async (p, t, ms = 6000) => assert.ok(await p.until(`document.body.innerText.includes(${JSON.stringify(t)})`, ms), `看不到「${t}」：` + await p.eval("document.querySelector('.together').innerText+JSON.stringify(hz.tg.st)"));
const at = (fr, t) => { let lo = 0, hi = fr.length; while (lo < hi) { const m = (lo + hi) >> 1; fr[m][0] <= t ? (lo = m + 1) : (hi = m); } const f = fr[lo - 1]; return f && t - f[0] < 150 ? f[1] + (t - f[0]) / 1000 : null; };
async function gap(ms) { await Promise.all([a, b].map((p) => p.eval("F.length=0"))); await sleep(ms); const [x, y] = await Promise.all([a, b].map((p) => p.eval("F"))), d = []; if (!x.length || !y.length) return []; for (let t = Math.max(x[0][0], y[0][0]); t < Math.min(x.at(-1)[0], y.at(-1)[0]); t += 40) { const p = at(x, t), q = at(y, t); if (p !== null && q !== null) d.push(Math.abs(p - q) * 1000); } return d; }
const settle = async (max = 12000) => { const t = Date.now(); while (Date.now() - t < max) { const d = await gap(400); if (d.length > 5 && med(d) < 80) return Date.now() - t; } return -1; }, say = (d) => `中位 ${Math.round(med(d))}ms、95% ${Math.round(pct(d, 0.95))}ms`;
const shot = async (p, n) => fs.writeFileSync(`${out}/tg-${n}.png`, await p.shot());
// 按控制条上的键 = 直接动 <video>，和人按的一样
const act = async (who, other, js, cond) => { const w = other.eval(`new Promise(r=>{const i=setInterval(()=>{if(${cond}){clearInterval(i);r(performance.timeOrigin+performance.now())}},4);setTimeout(()=>r(0),8000)})`); await sleep(500); const t = await who.eval(`(${js},performance.timeOrigin+performance.now())`); return Math.round((await w) - t); };

const a = await open(); await sees(a, "约个人一起看"); await press(a, "一起看"); await sees(a, "等人来"); await sleep(300); assert.ok(await a.eval("hz.player.v.paused"), "等人的时候停着"); await shot(a, "1-等人");
const b = await open(); await sees(b, "有人在等你一起看"); await shot(b, "2-邀请"); await press(b, "一起看"); await sees(b, "2 个人在一起看"); await sees(a, "2 个人在一起看");
const join = await settle(); assert.ok(join >= 0, "没对齐"); await sleep(3000); const calm = await gap(15000); await shot(b, "3-一起看");
const pause = await act(a, b, "hz.player.v.pause()", "hz.player.v.paused"); await sees(b, "对方暂停了"); await sleep(1800); const [pa, pb] = await Promise.all([a, b].map((p) => p.eval("hz.player.v.currentTime")));
const play = await act(b, a, "hz.player.v.play()", "!hz.player.v.paused"); await sleep(3000); const after = await gap(5000);
const jump = []; for (const [s, who, oth] of [[63, a, b], [21, b, a], [118, a, b]]) { await who.eval(`hz.player.v.currentTime=${s}`); await sees(oth, "对方跳到了"); jump.push(await settle()); const c = await oth.eval("hz.player.v.currentTime"); assert.ok(Math.abs(c - s) < 16, `跳到 ${s}，对方在 ${c}`); await sleep(1500); }
// 一边断线重连：回来自己跟上，房间不散
await b.eval("hz.link.pc.close()"); await sleep(5000); assert.equal(await b.eval("hz.link.redos"), 1); await sees(a, "2 个人在一起看"); const back = await settle();
// 一个人走了：另一个接着看，不被拖住。走之前正卡着、这边停下来等：最容易一直停住
await b.eval("hz.tg.say({t:'stall'})"); assert.ok(await a.until("hz.player.v.paused", 4000), "没停下来等对方");
await b.close(); await sees(a, "现在只有你一个人", 9000).catch(() => sees(a, "对方离开了")); const c0 = await a.eval("hz.player.v.currentTime"); await sleep(3000); const walked = (await a.eval("hz.player.v.currentTime")) - c0; assert.ok(walked > 2.5, "对方走后停住了 " + walked);
await press(a, "退出一起看"); await sees(a, "约个人一起看");
console.log(`${FILM}：进来 ${join}ms 对齐 | 平时相差 ${say(calm)} | 暂停传到对方 ${pause}ms，停在相差 ${Math.round(Math.abs(pa - pb) * 1000)}ms | 继续 ${play}ms，之后 ${say(after)} | 跳转后对齐 ${jump.join("/")}ms | 断线回来 ${back}ms 对齐`); assert.ok(jump.every((x) => x >= 0) && back >= 0 && med(calm) < 60);
process.exit(0);
