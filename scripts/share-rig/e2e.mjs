// 分享功能从头走到尾，用真的浏览器：成员分享 → 好友打开就放、拖动、字幕 → 申请 → 主人回复 → 再回 → 批准 → 好友看整个片库。
//   node scripts/share-rig/e2e.mjs <rig.mjs 打印的 JSON 文件> <Chrome 调试口> <截图目录>
import assert from "node:assert/strict";
import fs from "node:fs";
import { browser, sleep } from "./cdp.mjs";
const [, , file, port, out] = process.argv, R = JSON.parse(fs.readFileSync(file, "utf8")), B = await browser(+port);
const call = async (p, tok, body) => (await fetch(R.api + "/api/edge/request", { method: "POST", headers: tok ? { Authorization: `Bearer ${tok}` } : {}, body: JSON.stringify({ method: body ? "POST" : "GET", path: p, body: body ? Buffer.from(JSON.stringify(body)).toString("base64") : "" }) })).json();
const tm = (await call("/api/account/loginByPassword", "", { username: "x", password: R.member })).data.token;
const share = async (t, more = "") => { const j = await (await fetch(`${R.api}/k/${tm}/share/new?video=${R.films[t]}&days=7${more}`)).json(); assert.equal(j.status, 1, j.msg); return j.data.link.replace("https://hazel.direct", R.site).replace("/s/#", "/s/?lang=zh#"); };
const shot = async (p, n) => fs.writeFileSync(`${out}/${n}.png`, await p.shot());
const S = "({t:hz.player.v.currentTime,rs:hz.player.v.readyState,p:hz.player.v.paused,k:hz.player.kind,msg:hz.player.msg.textContent,err:hz.player.v.error?.message,dur:hz.player.v.duration,m:hz.link.marks,redos:hz.link.redos})";
const playing = async (p, what, ms = 30000) => { if (!(await p.until("hz.player?.v.currentTime>0.3&&!hz.player.v.paused", ms))) { await shot(p, "fail"); assert.fail(`${what} 没放起来：${JSON.stringify(await p.eval(S))} ${await p.eval("document.body.innerText.slice(0,300)")}`); } return p.eval(S); };
const seek = (p, s) => p.eval(`new Promise(r=>{const v=hz.player.v,t=performance.now(),f=(n,m)=>Math.abs(m.mediaTime-${s})<12?r(Math.round(performance.now()-t)):v.requestVideoFrameCallback(f);v.requestVideoFrameCallback(f);v.currentTime=${s};setTimeout(()=>r(-1),15000)})`);
const type = (p, sel, x) => p.eval(`{const e=document.querySelector(${JSON.stringify(sel)});e.value=${JSON.stringify(x)};e.dispatchEvent(new Event("input"))}`), press = (p, t) => p.eval(`{const b=[...document.querySelectorAll("button,a.btn")].find(b=>b.textContent.includes(${JSON.stringify(t)}));if(!b)throw new Error("没有按钮 ${t}");b.click()}`), sees = async (p, t, ms = 8000) => { if (!(await p.until(`document.body.innerText.includes(${JSON.stringify(t)})`, ms))) { await shot(p, "fail"); assert.fail(`看不到「${t}」：` + await p.eval("document.body.innerText.slice(0,600)")); } };

for (const [t, kind] of [["a", "file"], ["b", "hls"], ["c", ""]]) if (R.films[t]) {
  const p = await B.page(await share(t)); const s = await playing(p, t); if (kind) assert.equal(s.k, kind); assert.ok(await p.until("!hz.player.growing", 60000), "一直没切完"); const j = []; for (const x of [100, 20, 60]) { j.push(await seek(p, x)); await sleep(800); }
  await sleep(1000); const c = await p.eval("hz.player.v.currentTime"); await sleep(3000); const w = (await p.eval("hz.player.v.currentTime")) - c;
  console.log(`${t}（${s.k}） 连上 ${s.m.open}ms 出画面 ${s.m.picture}ms 跳转 ${j.join("/")}ms 3 秒走了 ${w.toFixed(1)}`); assert.ok(j.every((x) => x >= 0) && w > 2.5); await p.close();
}
{ // 没有 Service Worker（聊天软件里的浏览器）：MP4 也要能放
  const p = await B.page("about:blank", `Object.defineProperty(Navigator.prototype,"serviceWorker",{get:()=>undefined})`, await share("a")); const s = await playing(p, "没有 Service Worker"); assert.equal(s.k, "hls"); console.log("没有 Service Worker：出画面", s.m.picture, "ms 跳转", await seek(p, 60)); await p.close();
}
{ // 断线自己连回来
  const p = await B.page(await share("a", "&at=65")); await playing(p, "从中间开始"); assert.ok(await p.until("hz.player.v.currentTime>64")); await p.eval("hz.link.pc.close()"); await sleep(4000); const s = await p.eval(S); assert.equal(s.redos, 1); assert.ok((await seek(p, 100)) >= 0); console.log("断线重连后能跳"); await p.close();
}
const link = await share("a"), g = await B.page(link); await playing(g, "好友"); await shot(g, "1-好友看片");
assert.ok(await g.until("hz.player.v.textTracks[0]?.cues?.length>0", 8000), "字幕"); 
await sees(g, "还想看对方的其他片子吗"); await press(g, "向主人申请"); await type(g, "form input", "小红"); await type(g, "form textarea", "想看"); await press(g, "发给主人"); await sees(g, "至少 10 个字");
await type(g, "form textarea", "我是小红，小明的同事，想看看你的纪录片 https://example.com"); await shot(g, "2-好友申请"); await press(g, "发给主人"); await sees(g, "申请已送到主人那里"); assert.equal(await g.eval("document.querySelectorAll('.talk a').length"), 0, "网址不能点");
const o = await B.page(`${R.site}/s/library?lang=zh#${R.fp}`); await sees(o, "连接码"); await type(o, "form input", "AAAA-BBBB-CCCC"); await press(o, "打开片库"); await sees(o, "连接码不对"); await type(o, "form input", R.admin.toLowerCase()); await press(o, "打开片库"); await sees(o, "小红", 15000); await sleep(1000); // 先画旧的、马上再画一遍新的：太快打字会被冲掉
await type(o, "textarea", "你好，想看哪一类？"); await press(o, "回信"); await sees(o, "等对方回信"); await g.eval("document.activeElement?.blur()"); await sees(g, "主人回复你了", 30000);
await type(g, "form textarea", "自然类的"); await press(g, "回复"); await sees(g, "主人回复以后才能"); await sees(o, "自然类的", 45000); await shot(o, "3-主人处理"); await press(o, "同意"); await sees(o, "处理过的"); await o.eval("document.querySelector('details').open=true"); await sees(o, "已通过，到"); await sees(g, "主人同意了", 30000); await shot(g, "4-好友通过");
await g.eval("location.href=[...document.querySelectorAll('a')].find(a=>a.href.includes('/s/library')).href+'';0"); await sees(g, "片库", 15000); assert.ok(await g.until(`document.querySelectorAll('.film').length===${Object.keys(R.films).length}`), "看得到整个片库"); assert.ok(await g.until("[...document.querySelectorAll('.film span')].every(s=>s.style.backgroundImage)", 15000), "封面"); await shot(g, "5-好友的片库");
await g.eval("document.querySelector('.film').click()"); await playing(g, "片库里放片"); await press(g, "生成链接"); assert.ok(await g.until("document.querySelector('.more input')?.value.includes('/s/#')")); await shot(g, "6-片库放片");
await press(o, "分享设置"); await sees(o, "所有分享"); await shot(o, "7-设置"); await press(o, "停止分享"); await sees(o, "已经结束的"); await o.eval("document.querySelector('details').open=true"); await sees(o, "已停止"); console.log("申请、对话、批准、片库、停止 都通过");
{ const p = await B.page(link); const st = await p.until("document.body.innerText.match(/到期|停掉|还想看/)?.[0]", 15000); console.log("再打开第一条链接：", st); await p.close(); }
for (const p of [g, o]) await p.close(); B.close(); process.exit(0);
