// 分享的规则（shares.mjs）和接口权限：访客只看得到那一部；申请理由必填、主人不回就不能再说、最多三轮；批准后是限期的连接码
import { spawn, execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { guestMay, openShares, RULES } from "../nas-backend/shares.mjs";
import { idOf, listDevices, addDevice } from "../nas-backend/codes-lib.mjs";

const dir = fs.mkdtempSync(path.join(os.tmpdir(), "hazel-share-"));
const DAY = 86400e3; let T = Date.now();
const codesFile = path.join(dir, "codes.json"), webFile = path.join(dir, "net", "web.json");
const members = new Set(["aaaaaaaa", "bbbbbbbb"]);
const S = openShares({ file: path.join(dir, "shares.json"), webFile, codesFile, filmTitle: (id) => ({ 1: "山谷", 2: "海" })[id] || "", fp: () => "f".repeat(52), isMember: (id) => members.has(id), now: () => T });
const ann = { id: "aaaaaaaa", name: "小明" }, owner = { id: "bbbbbbbb", name: "主人", admin: true };
const g = (n) => `guest-${n}-`.padEnd(24, "x"), bad = (f, re, m) => assert.throws(f, re, m), web = () => JSON.parse(fs.readFileSync(webFile, "utf8"));
const WHY = "我是小红，小明的同事，想看看你的纪录片";

const a = S.create(ann, { video: 1, days: 7, at: 95.7 });
assert.match(a.link, /^https:\/\/hazel\.direct\/s\/#f{10}[0-9A-Za-z]{16}$/);
bad(() => S.create(ann, { video: 9, days: 7 }), /影片不存在/); bad(() => S.create(ann, { video: 1, days: 99 }), /有效期/);
const cut = (l) => l.split("#")[1].match(/^.{10}(.{4})(.{12})$/).slice(1);
assert.ok(a.link.length <= 51, "链接要短：" + a.link.length);
const [id, secret] = cut(a.link), s = S.fromToken(`s-${id}-${secret}`);
assert.ok(s); assert.equal(S.fromToken(`s-${id}-${"x".repeat(12)}`), null, "密钥不对"); assert.equal(S.fromToken("../x"), null);
assert.equal(web().shares[id].secret, secret); assert.equal(web().max, RULES.viewers);
let o = S.open(s, g(1)); assert.equal(o.state, "ok"); assert.equal(o.from, 95); assert.equal(o.by, "小明"); assert.ok(!o.request);
for (let i = 2; i <= RULES.devices; i++) assert.equal(S.open(s, g(i)).state, "ok");
assert.equal(S.open(s, g(99)).state, "full", "打开过的设备数有上限"); assert.equal(S.open(s, g(1)).state, "ok", "来过的不受影响");

// 申请：理由必填、不能敷衍；一个人一份；每条链接三份
for (const [name, reason, re] of [["", WHY, /名字/], ["小红", "", /理由/], ["小红", "求key", /理由/], ["小红", "哈哈哈哈哈哈哈哈哈哈哈哈哈", /认真/], ["小红", "长".repeat(201), /最长 200/]]) bad(() => S.apply(s, g(1), { name, reason }), re);
S.apply(s, g(1), { name: "小红‮", reason: WHY + "\n​谢谢" });
bad(() => S.apply(s, g(1), { name: "小红", reason: WHY }), /已经有一份/);
S.apply(s, g(2), { name: "乙", reason: WHY }); S.apply(s, g(3), { name: "丙", reason: WHY });
bad(() => S.apply(s, g(4), { name: "丁", reason: WHY }), /暂时不接受/, "一条链接最多三份");
const find = (n) => S.admin().requests.find((r) => r.name === n);
let r = find("小红"); assert.equal(r.msgs[0].t, WHY + " 谢谢", "看不见的字符去掉"); assert.equal(r.left, 3);

// 对话：主人不回不能再说；三轮用完只剩批准和拒绝
bad(() => S.reply(s, g(1), "在吗"), /等主人回复/);
for (let k = 1; k <= 3; k++) {
  S.answer({ id: r.id, action: "say", text: `第${k}问` }); bad(() => S.answer({ id: r.id, action: "say", text: "再问" }), k < 3 ? /等对方回复/ : /三轮/);
  assert.equal(S.open(s, g(1)).request.canSay, true); S.reply(s, g(1), `第${k}答`); bad(() => S.reply(s, g(1), "补一句"), /等主人回复/);
}
bad(() => S.answer({ id: r.id, action: "say", text: "第四问" }), /三轮已经用完/);
assert.equal(find("小红").msgs.length, 7);
assert.deepEqual(Object.keys(S.mine(ann)[0].requests[0]).sort(), ["at", "name", "state"], "分享的人只看得到状态");
assert.equal(S.mine(owner).length, 0);

// 批准 = 限期的连接码；到点失效
S.answer({ id: r.id, action: "approve", days: 7 }); bad(() => S.answer({ id: r.id, action: "deny" }), /已经处理过/);
o = S.open(s, g(1)); assert.equal(o.request.state, "approved"); assert.ok(o.request.code);
let dev = listDevices(codesFile).find((d) => d.id === idOf(o.request.code)); assert.equal(dev.name, "小红"); assert.match(dev.note, /小明 分享《山谷》/); assert.equal(dev.revoked, false);
const doc = JSON.parse(fs.readFileSync(codesFile, "utf8")); doc.codes[0].until = Date.now() - 1; fs.writeFileSync(codesFile, JSON.stringify(doc)); assert.equal(listDevices(codesFile)[0].revoked, true, "限期的到点失效");
bad(() => S.apply(s, g(1), { name: "小红", reason: WHY }), /已经通过/);
// 拒绝：30 天内不能再来；拉黑：不再接受
S.answer({ id: find("乙").id, action: "deny" }); bad(() => S.apply(s, g(2), { name: "乙", reason: WHY }), /30 天后/);
S.answer({ id: find("丙").id, action: "block" }); assert.equal(S.open(s, g(3)).ask, false); assert.equal(S.open(s, g(3)).request.state, "denied"); assert.equal(S.admin().blocked, 1);
// 没人理的 14 天自动关；分享到期后链接还能回来看结果，但片子看不了
S.apply(s, g(4), { name: "丁", reason: WHY }); T += 8 * DAY; o = S.open(s, g(4)); assert.equal(o.state, "expired"); assert.equal(o.request.state, "pending"); assert.equal(S.live(s), false);
S.set({}); assert.ok(web().shares[id], "申请没结束，链接还连得上"); T += 7 * DAY; assert.equal(S.admin().requests.find((x) => x.name === "丁").state, "expired");
T += 31 * DAY; S.set({}); assert.equal(S.admin().requests.length, 0, "结束 30 天后删掉对话"); assert.equal(web().shares[id], undefined);
// 停、关、分享人被撤销
const b = S.create(ann, { video: 2, days: 1 }), bid = cut(b.link)[0], bt = S.fromToken(`s-${cut(b.link).join("-")}`);
bad(() => S.stop({ id: "cccccccc", name: "别人" }, bid), /没有这条/); assert.ok(S.live(bt));
S.set({ on: false }); assert.equal(S.live(bt), false); assert.equal(web().shares[bid], undefined); bad(() => S.create(ann, { video: 1 }), /关闭了分享/); S.set({ on: true }); assert.ok(web().shares[bid]);
members.delete("aaaaaaaa"); assert.equal(S.live(bt), false, "分享人被撤销，他发的也失效"); S.allow(); assert.equal(web().shares[bid], undefined, "名单里也没了"); members.add("aaaaaaaa");
S.stop(owner, bid); assert.equal(S.live(bt), false); assert.equal(web().shares[bid], undefined);
// 访客碰得到的：那一部的几种地址；编号只是开头相同的不算
const may = (p) => guestMay({ video: 1, ep: 1 }, p);
for (const p of ["/media/file/1/1.mkv", "/media/vfile/1/1.mp4", "/media/pfile/1/1-0123456789.mp4", "/media/hls/1/1/index.m3u8"]) assert.ok(may(p), p);
for (const p of ["/media/vfile/1/2.mp4", "/media/vfile/1/11.mp4", "/media/vfile/11/1.mp4", "/media/pfile/1/2-0123456789.mp4", "/media/pfile/11/1-0123456789.mp4", "/media/pfile/1/11-0123456789.mp4", "/media/vfile/", "/media/pfile/1/"]) assert.ok(!may(p), p);
S.close(); console.log("规则 ✓");

/* ── 接口权限：真的服务端 ── */
fs.rmSync(dir, { recursive: true, force: true }); fs.mkdirSync(path.join(dir, "media", "分类"), { recursive: true });
const mk = (n, ...x) => execFileSync("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "testsrc=s=128x72:d=3:r=10", ...x, path.join(dir, "media", "分类", n)]);
mk("a.mp4", "-c:v", "libx264", "-pix_fmt", "yuv420p"); mk("b.mkv", "-c:v", "libx264", "-pix_fmt", "yuv420p"); mk("c.avi", "-c:v", "mpeg4");
const DATA = path.join(dir, "data"); fs.mkdirSync(DATA); const cf = path.join(DATA, "codes.json");
const admin = addDevice(cf, "主人", { admin: true }).code, member = addDevice(cf, "小明").code;
// 假的网络组件：只报一行状态，够服务端认为「远程访问开着」
const bin = path.join(dir, "hazel-net"); fs.writeFileSync(bin, `#!/bin/sh\necho '{"fp":"${"g".repeat(52)}","port":1,"online":true}'\ncat >/dev/null\n`, { mode: 0o755 });
const PORT = 18000 + Math.floor(Math.random() * 9000), B = `http://127.0.0.1:${PORT}`; let log = "";
const srv = spawn("node", ["nas-backend/server.mjs", path.join(dir, "media"), "--port", String(PORT)], { env: { ...process.env, DATA_DIR: DATA, HAZEL_NET_BIN: bin } });
srv.stdout.on("data", (x) => (log += x)); srv.stderr.on("data", (x) => (log += x));
const done = (c) => { srv.kill("SIGKILL"); fs.rmSync(dir, { recursive: true, force: true }); process.exit(c); };
process.on("uncaughtException", (e) => { console.error(e, "\n--- log\n" + log); done(1); });
for (let i = 0; i < 100; i++) { try { if ((await fetch(B + "/health")).ok) break; } catch {} await new Promise((f) => setTimeout(f, 100)); }
const edge = async (p, tok, body) => (await fetch(B + "/api/edge/request", { method: "POST", headers: tok ? { Authorization: `Bearer ${tok}` } : {}, body: JSON.stringify({ method: body ? "POST" : "GET", path: p, body: body ? Buffer.from(JSON.stringify(body)).toString("base64") : "" }) })).json();
const login = async (c) => (await edge("/api/account/loginByPassword", "", { username: "x", password: c })).data.token;
const tm = await login(member), ta = await login(admin);
const get = async (t, p, lang) => (await fetch(`${B}/k/${t}${p}`, { headers: lang ? { "accept-language": lang } : {} })).json(), send = async (t, p, b) => (await fetch(`${B}/k/${t}${p}`, { method: "POST", body: JSON.stringify(b) })).json(), code = async (t, p) => (await fetch(`${B}/k/${t}${p}`)).status;
const films = Object.fromEntries((await edge("/api/videos?size=50", tm)).data.items.map((v) => [v.title, v.id]));
for (let i = 0; i < 50 && !(await get(tm, "/share/caps")).data.on; i++) await new Promise((f) => setTimeout(f, 100));
assert.equal((await get(tm, "/share/caps")).data.on, true);
let x = await get(tm, `/share/new?video=${films.a}&days=7`); assert.equal(x.status, 1); assert.ok(x.data.link.includes("#" + "g".repeat(10)));
const [i2, k2] = cut(x.data.link), tg = `s-${i2}-${k2}`, G = "g=" + g(1);
x = await get(tg, `/share/guest/open?${G}`); assert.equal(x.data.state, "ok"); assert.equal(x.data.title, "a"); assert.equal(x.data.by, "小明");
x = await get(tg, `/share/guest/play?${G}`); assert.equal(x.data.kind, "file"); assert.ok(x.data.url.startsWith(`/k/${tg}/media/file/`));
assert.equal((await fetch(B + x.data.url, { headers: { range: "bytes=0-9" } })).status, 206); assert.equal(await code(tg, `/media/cover/${films.a}.jpg`), 200);
// App 打开链接（raw=1）：给它平常点播的那种地址，也只有这一部
const magic = async (u) => { const f = await fetch(B + u, { headers: { range: "bytes=0-3" } }); assert.equal(f.status, 206, u); return Buffer.from(await f.arrayBuffer()).toString("hex"); };
x = await get(tg, `/share/guest/play?${G}&raw=1`); assert.equal(x.data.kind, "file"); assert.equal(x.data.url, `/k/${tg}/media/vfile/${films.a}/1.mp4`); assert.ok(x.data.duration > 2); assert.equal(await magic(x.data.url), "1a45dfa3", "MP4 拼成虚拟 MKV 给 mpv");
assert.equal(await code(tg, `/media/vfile/${films.b}/1.mp4`), 403); assert.equal(await code(tg, `/media/pfile/${films.b}/1-0123456789.mp4`), 403);
// 访客碰不到的：别的片子、片库、管理、原接口、分享别人、登录信息
for (const p of [`/media/file/${films.b}/1.mkv`, `/media/cover/${films.b}.jpg`, `/media/vfile/${films.b}/1.mkv`, "/library/status", "/library/ids", "/admin/devices", "/share/mine", "/share/admin", `/share/new?video=${films.b}`, "/api/net", `/sub/${films.a}/1/start`, `/sub/${films.b}/1/cues.json`, `/media/file/${films.a}/../${films.b}/1.mkv`, "/setup"]) assert.notEqual(await code(tg, p), 200, "访客不该碰到 " + p);
assert.equal((await edge("/api/videos", tg)).status, 0, "访客的凭证不能当登录用");
assert.equal((await fetch(`${B}/k/${tg}/api/edge/request`, { method: "POST", body: JSON.stringify({ method: "GET", path: "/api/videos" }) })).status, 403);
x = await get(tm, `/share/new?video=${films.b}&days=1`); const tb = "s-" + cut(x.data.link).join("-");
x = await get(tb, `/share/guest/play?${G}`); assert.equal(x.data.kind, "hls", "MKV 切片放"); const pl = await (await fetch(B + x.data.url)).text(); assert.match(pl, /#EXTM3U/);
assert.equal((await fetch(new URL(/^seg.*$/m.exec(pl)[0], B + x.data.url))).status, 200);
x = await get(tb, `/share/guest/play?${G}&raw=1`); assert.equal(x.data.kind, "file", "MKV 给 App 原文件"); assert.equal(x.data.url, `/k/${tb}/media/file/${films.b}/1.mkv`); assert.equal(await magic(x.data.url), "1a45dfa3");
// 老编码：备好之前切片，备好以后给备好的那份
const tc = "s-" + cut((await get(tm, `/share/new?video=${films.c}&days=1`)).data.link).join("-");
x = await get(tc, `/share/guest/play?${G}&raw=1`); assert.ok(x.data.kind === "hls" ? x.data.url === `/k/${tc}/media/hls/${films.c}/1/index.m3u8` : /\/media\/pfile\//.test(x.data.url), x.data.url);
for (let i = 0; i < 90 && x.data.kind === "hls"; i++) { await new Promise((f) => setTimeout(f, 1000)); x = await get(tc, `/share/guest/play?${G}&raw=1`); }
assert.match(x.data.url, new RegExp(`^/k/${tc}/media/pfile/${films.c}/1-[0-9a-f]{10}\\.mp4$`)); assert.equal(await magic(x.data.url), "1a45dfa3");
assert.equal((await get(tc, `/share/guest/play?${G}`)).data.url, `/k/${tc}/media/web/${films.c}/1.mp4`, "浏览器照旧");
// 申请 → 主人对话 → 批准 → 拿到的码能登录、能看全部
assert.equal((await get(tg, `/share/guest/apply?${G}`)).status, 0, "改东西的只收 POST");
x = await send(tg, `/share/guest/apply?${G}`, { name: "小红", reason: "hi" }); assert.equal(x.status, 0); assert.match((await (await fetch(`${B}/k/${tg}/share/guest/apply?${G}`, { method: "POST", headers: { "accept-language": "en" }, body: JSON.stringify({ name: "Red", reason: "hi" }) })).json()).msg, /at least 10/);
x = await send(tg, `/share/guest/apply?${G}`, { name: "小红", reason: WHY }); assert.equal(x.data.request.state, "pending");
assert.equal((await fetch(`${B}/k/${tm}/share/admin`)).status, 403, "普通成员看不到申请内容");
x = await get(ta, "/share/admin"); const rid = x.data.requests[0].id; await send(ta, "/share/admin/answer", { id: rid, action: "say", text: "你好，哪位？" });
x = await get(tg, `/share/guest/open?${G}`); assert.equal(x.data.request.msgs.at(-1).t, "你好，哪位？"); assert.equal(x.data.request.canSay, true);
x = await send(ta, "/share/admin/answer", { id: rid, action: "approve", days: 30 }); assert.equal(x.data.requests[0].state, "approved");
x = await get(tg, `/share/guest/open?${G}`); const tn = await login(x.data.request.code); assert.equal((await edge("/api/videos", tn)).data.items.length, 3, "批准后看得到整个片库");
x = await get(tn, `/share/play?video=${films.b}`); assert.equal(x.data.kind, "hls"); assert.ok(x.data.url.startsWith(`/k/${tn}/`));
// 分享人被撤销：他发的链接马上看不了
const mid = (await get(ta, "/admin/devices")).data.devices.find((d) => d.name === "小明").id; await get(ta, `/admin/devices/revoke?id=${mid}`); await new Promise((f) => setTimeout(f, 2100));
assert.equal((await get(tg, `/share/guest/open?${G}`)).data.state, "expired"); assert.equal(await code(tg, `/media/cover/${films.a}.jpg`), 403);
console.log("接口权限 ✓"); done(0);
