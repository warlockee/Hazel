// 截图：分享页、网页片库、管理页、服务器设置页，电脑和手机、白天和夜里。用法同 e2e.mjs，最后一个参数是输出目录
import fs from "node:fs"; import { browser, sleep } from "./cdp.mjs";
const [, , file, port, out] = process.argv, R = JSON.parse(fs.readFileSync(file, "utf8")), B = await browser(+port), ids = Object.entries(R.films);
const call = async (p, tok, body) => (await fetch(R.api + "/api/edge/request", { method: "POST", headers: tok ? { Authorization: `Bearer ${tok}` } : {}, body: JSON.stringify({ method: "POST", path: p, body: Buffer.from(JSON.stringify(body)).toString("base64") }) })).json();
const login = async (c) => (await call("/api/account/loginByPassword", "", { username: "x", password: c })).data.token, tm = await login(R.member), ta = await login(R.admin);
const get = async (t, p, b) => (await fetch(`${R.api}/k/${t}${p}`, b ? { method: "POST", body: JSON.stringify(b) } : {})).json(), links = [];
for (const [i, [, id]] of ids.entries()) links.push((await get(i % 2 ? ta : tm, `/share/new?video=${id}&days=${[7, 30, 1][i % 3]}`)).data.link);
const g = (i) => links[i].split("#")[1].replace(/^.{10}(.{4})(.{12})$/, "s-$1-$2"), me = (n) => "g=" + n.padEnd(24, "x");
const ask = (i, n, name, reason) => get(g(i), `/share/guest/apply?${me(n)}`, { name, reason });
for (const n of ["red", "ana"]) await get(g(0), `/share/guest/open?${me(n)}`);
await ask(1, "old", "老周", "我是老周，上次来吃饭的时候你说可以借我看"); await ask(1, "who", "陌生人", "你好你好，可以给我看一下全部的片子吗");
await ask(0, "red", "小红", "我是小红，小明在设计院的同事。上周他给我看了这部，画面太好了，想把你收藏的几部风景片都看一遍。"); await ask(2, "ana", "Ana", "Hi, I'm Ana from the film club. Could I see the rest of your collection?");
const adm = async () => (await get(ta, "/share/admin")).data.requests, by = async (n) => (await adm()).find((r) => r.name === n).id, ans = (id, b) => get(ta, "/share/admin/answer", { id, ...b });
await ans(await by("小红"), { action: "say", text: "欢迎。你平时喜欢看哪一类？" }); await get(g(0), `/share/guest/reply?${me("red")}`, { text: "自然和旅行的都喜欢，海边的最好。" }); await ans(await by("老周"), { action: "approve", days: 0 }); await ans(await by("陌生人"), { action: "deny" });
const key = (await import("node:crypto")).createHash; void key;
for (const [size, w, h, m] of [["d", 1280, 860, false], ["m", 390, 844, true]]) for (const tone of size === "d" ? ["light", "dark"] : ["light"]) {
  const shot = async (p, n) => { await sleep(900); fs.writeFileSync(`${out}/look-${size}-${tone}-${n}.png`, await p.full()); }, open = async (u, before = "") => { const p = await B.page("about:blank", before); await p.view(w, h, m, tone); await p.go(u); return p; };
  let p = await open(R.api + "/setup"); await shot(p, "setup"); await p.close();
  p = await open(`${R.site}/s/library?lang=zh#${R.fp}`); await p.until("document.querySelector('form input')"); await shot(p, "login");
  await p.eval(`{const e=document.querySelector("form input");e.value="${R.admin}";document.querySelector("form .btn").click()}`); await p.until("document.querySelector('.letter')", 15000); await sleep(1500); await shot(p, "asks");
  for (const [i, n] of [[3, "rules"], [1, "shares"], [0, "films"]]) { await p.eval(`document.querySelectorAll('.tabs button')[${i}].click()`); await p.until("document.querySelector('.item,.film,.rule')", 9000); await sleep(1500); await shot(p, n); }
  await p.eval("document.querySelector('.film').click()"); await p.until("hz.player?.v.currentTime>0.5", 15000); await shot(p, "watch"); await p.close();
  p = await open(links[0].replace("https://hazel.direct", R.site).replace("/s/#", "/s/?lang=zh#"), `localStorage.setItem("hz-me","${"0".repeat(32)}")`); await p.until("hz.player?.v.currentTime>0.5", 15000); await shot(p, "guest"); await p.eval("document.querySelector('.more .btn').click()"); await shot(p, "guest-ask"); await p.close();
}
process.exit(0);
