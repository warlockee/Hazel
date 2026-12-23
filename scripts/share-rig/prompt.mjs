// 分享页「播放是不是很慢？」那一条：各种设备的样子（点之前、点之后、卡过以后），和它该做、不该做的事。用法同 e2e.mjs，最后一个参数是截图目录
import assert from "node:assert/strict"; import fs from "node:fs"; import { browser, sleep } from "./cdp.mjs";
const [, , file, port, out] = process.argv, R = JSON.parse(fs.readFileSync(file, "utf8")), B = await browser(+port);
const call = async (p, body) => (await fetch(R.api + "/api/edge/request", { method: "POST", body: JSON.stringify({ method: "POST", path: p, body: Buffer.from(JSON.stringify(body)).toString("base64") }) })).json();
const tm = (await call("/api/account/loginByPassword", { username: "x", password: R.member })).data.token;
const share = async (t = "a") => (await (await fetch(`${R.api}/k/${tm}/share/new?video=${R.films[t]}&days=7`)).json()).data.link;
const A = "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36", I = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1";
const UA = { win: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36", linux: "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36", android: A, iphone: I, "wechat-android": A.replace("Pixel 9", "Pixel 9; wv") + " MicroMessenger/8.0.60", "wechat-iphone": I + " MicroMessenger/8.0.60" };
let link = await share(), used = 0; const next = async () => { if (++used > 6) { link = await share(); used = 1; } return link; }; // 一条链接最多 8 台设备
// Linux 上的 Chrome 不管装没装都弹「要打开 xdg-open 吗」（页面失去焦点，等于装了）。Windows、Mac、安卓上没装就什么都不发生：这里把失去焦点那一下吃掉来扮。has：装了
const NONE = 'addEventListener("blur",(e)=>e.isTrusted&&e.stopImmediatePropagation(),true);document.hasFocus=()=>true;';
const open = async (os, tone = "light", lang = "zh", url, has) => {
  const p = await B.page("about:blank", `${has ? "" : NONE}Object.defineProperty(Navigator.prototype,"userAgent",{get:()=>${JSON.stringify(UA[os])}})`), m = !["win", "linux"].includes(os); await p.view(m ? 390 : 1280, m ? 844 : 860, m, tone);
  p.url = (url || await next()).replace("https://hazel.direct", R.site).replace("/s/#", `/s/?lang=${lang}#`); await p.go(p.url); return p;
};
const playing = async (p) => assert.ok(await p.until("hz.player?.v.currentTime>0.5&&!hz.player.v.paused&&hz.info!==0", 20000), "没放起来：" + await p.eval("document.body.innerText.slice(0,300)"));
const text = (p) => p.eval("getapp.hidden?'':getapp.innerText"), press = (p) => p.tap("#getapp button"), ok = (x) => console.log("✓", x);
const shot = async (p, n) => { await sleep(500); await p.eval("scrollTo(0,0)"); fs.writeFileSync(`${out}/${n}.png`, await p.full()); };

for (const [os, tone, lang] of [["win", "light", "zh"], ["win", "dark", "zh"], ["win", "light", "en"], ["win", "dark", "en"], ["android", "light", "zh"], ["android", "dark", "zh"], ["android", "light", "en"], ["android", "dark", "en"], ["iphone", "light", "zh"], ["iphone", "dark", "en"], ["wechat-android", "light", "zh"], ["wechat-android", "dark", "en"], ["wechat-iphone", "light", "zh"], ["wechat-iphone", "dark", "en"]]) {
  const n = `${os}-${tone}-${lang}`, p = await open(os, tone, lang); await playing(p); await p.until("!getapp.hidden"); await shot(p, n + "-1");
  const s = await text(p), get = !os.includes("iphone"); assert.equal(/播放是不是很慢？下载 Hazel 播放器吧。|Playing slowly\? Get the Hazel player\./.test(s), get, s); assert.equal(await p.eval("document.documentElement.scrollWidth<=innerWidth"), true, "横向溢出");
  if (os.startsWith("wechat")) { assert.equal(await p.eval("getapp.querySelectorAll('a,button').length"), 0); await p.close(); ok(n + "：" + s.replace(/\s+/g, " ")); continue; }
  assert.equal(await p.eval("getapp.querySelectorAll('a').length"), get ? 1 : 0);
  const at = await p.eval("hz.player.v.currentTime"); await press(p); await sleep(1300); assert.equal(await p.eval("getapp.querySelector('p').textContent"), ""); await sleep(1200);
  const a = await p.eval("({u:location.href,t:hz.player.v.currentTime,p:hz.player.v.paused,r:hz.link.redos,s:getapp.querySelector('p').textContent})");
  assert.equal(a.u, p.url); assert.ok(!a.p && a.t > at + 1.5, JSON.stringify(a)); assert.equal(a.r, 0); assert.match(a.s, /没打开|Didn't open/); await shot(p, n + "-2-pressed"); await p.close(); ok(n + "：点了没装，页面没动、片子没停");
}
{ const p = await open("linux"); await playing(p); await sleep(500); assert.equal(await text(p), ""); await p.close(); ok("Linux：不出现"); }
{ const p = await open("win", "light", "zh", undefined, true); await playing(p); await press(p); await sleep(2000); assert.deepEqual(await p.eval("[hz.player.v.paused,getapp.querySelector('p').textContent]"), [true, ""]); await p.close(); ok("App 打开了：这边停下，不说没装"); }
{ // 一起看着的时候走开：自己退出，不叫别人也暂停。同一个 Chrome 里后面这几次不一定再弹那个框，失去焦点由这里补上
  const l = await share(), p = await open("win", "light", "zh", l), q = await open("win", "light", "zh", l); await playing(p); await playing(q);
  await p.until("hz.tg.st?.here>1"); await p.eval("hz.tg.join()"); await q.until("hz.tg.st?.peers>0"); await q.eval("hz.tg.join()"); await sleep(3000); assert.ok(await q.eval("hz.tg.st.peers>1&&!hz.player.v.paused"));
  await press(p); await p.eval("dispatchEvent(new Event('blur'))"); await sleep(2500); assert.deepEqual([await p.eval("hz.player.v.paused"), await p.eval("hz.tg.on"), await q.eval("hz.player.v.paused")], [true, false, false]); await p.close(); await q.close(); ok("一起看时走开：对方没被暂停");
}
{ // 真的断粮：收到的数据先扣着，放快一点把存货放完，等到连着停了 2.3 秒（机器忙的时候会先闪一下又接上，那不算）
  const hold = `(async()=>{const l=hz.link,v=hz.player.v,r=l.recv,q=[];l.recv=function(d){this.heard=performance.now();typeof d==="string"?r.call(this,d):q.push(d)};v.playbackRate=8;const t=Date.now();let low=0;while(Date.now()-t<40000){if(v.readyState>2)low=0;else if(Date.now()-(low||=Date.now())>2300)break;await new Promise(r=>setTimeout(r,50))}const rs=v.readyState,at=v.currentTime;v.playbackRate=1;l.recv=r;q.forEach((d)=>r.call(l,d));return [rs,at]})()`;
  for (const [os, tone, lang] of [["win", "light", "zh"], ["win", "dark", "en"], ["android", "light", "zh"], ["android", "dark", "en"], ["wechat-android", "light", "zh"]]) {
    const p = await open(os, tone, lang, await share()); await playing(p); const loud = () => p.eval("getapp.className.includes('loud')"), a = await p.eval(hold); assert.ok(a[0] < 3, "没断粮 " + a); assert.equal(await loud(), false, "一次就醒目了"); await p.until("!hz.player.v.paused&&hz.player.v.readyState>2"); await sleep(3000);
    const b = await p.eval(hold); assert.ok(b[0] < 3, "没断粮 " + b); assert.equal(await loud(), true, "卡了两次还没醒目"); await p.until("hz.player.v.readyState>2"); await shot(p, `${os}-${tone}-${lang}-3-stalled`); await p.close(); ok(`${os} 真卡两次：醒目（停在 ${a[1].toFixed(1)}、${b[1].toFixed(1)} 秒）`);
  }
}
{ const p = await open("win"); await playing(p); await sleep(1500); await p.eval("hz.link.redo()"); await sleep(1500); await p.eval("hz.player.v.currentTime=hz.player.v.duration*0.7"); await sleep(4000); await p.eval("hz.player.v.pause()"); await sleep(2000); assert.deepEqual(await p.eval("[hz.link.redos,getapp.className]"), [1, "getapp"]); await p.close(); ok("画面没停的重连、拖动、暂停：都不算卡"); }
{ const l = await share(), [, id, key] = /#.{10}(.{4})(.{12})$/.exec(l); for (let i = 0; i < 8; i++) await fetch(`${R.api}/k/s-${id}-${key}/share/guest/open?g=${String(i).padStart(32, "0")}`);
  const p = await open("win", "light", "zh", l); await p.until("hz.player.msg.textContent.includes('8 台')"); assert.equal(await text(p), ""); await shot(p, "full"); await p.close(); ok("人满了：不出现");
  const q = await open("win", "light", "zh", await share()); await playing(q); await q.eval("hz.link.ondead(new Error('expired'))"); assert.equal(await text(q), ""); await q.close(); ok("放着放着到期：收起来"); }
{ // App 打开的 /s/web：照样能放，不劝，复制出来的是平常那条
  const l = await share(), p = await B.page("about:blank", `${NONE}Object.defineProperty(Navigator.prototype,"userAgent",{get:()=>${JSON.stringify(UA.android)}});navigator.clipboard.writeText=async(x)=>{window.got=x}`); await p.view(390, 844, true, "light");
  await p.go(l.replace("https://hazel.direct", R.site).replace("/s/#", "/s/web?lang=zh#")); await playing(p); assert.equal(await p.eval("hz.player.kind"), "file"); assert.ok(await p.until("hz.tg?.st")); await sleep(500); assert.equal(await text(p), "");
  await p.tap("#together button"); await p.until("together.innerText.includes('复制链接')"); await p.tap("#together button"); assert.equal(await p.until("window.got"), l.replace("https://hazel.direct", R.site)); await shot(p, "web-android-light-zh"); await p.close(); ok("/s/web：能放、不劝、复制的是 /s/#…");
}
process.exit(0);
