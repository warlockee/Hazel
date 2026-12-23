// 远程访问端到端：服务端带着 hazel-net 启动；一台“设备”（hazel-nettest tunnel，和 App 用同一段代码）
// 凭邀请里的地址和连接码直接连上并配对——牵线服务不可用也行；经直连登录、取片库、建邀请；吊销后被断开。
// 需要 Go 工具链（没有就跳过）。
import { spawn, execFileSync, spawnSync } from "node:child_process";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const go = [process.env.GO, path.join(os.homedir(), ".local/opt/go/bin/go"), "go"].find((g) => g && spawnSync(g, ["version"]).status === 0);
if (!go) { console.log("跳过：没有 Go 工具链"); process.exit(0); }
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "hazel-net-"));
for (const [cwd, pkg] of [["net/cmd/hazel-net", "."], ["net", "./cmd/hazel-nettest"]]) execFileSync(go, ["build", "-o", dir, pkg], { cwd, stdio: "inherit", env: { ...process.env, CGO_ENABLED: "0" } });

fs.mkdirSync(path.join(dir, "media", "分类"), { recursive: true });
// 要是真的视频：服务端会把播不了的文件从片库里拿掉
execFileSync("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "color=c=black:s=64x64:d=1", "-pix_fmt", "yuv420p", path.join(dir, "media", "分类", "a.mp4")]);
const DATA = path.join(dir, "data"); fs.mkdirSync(DATA);
const rnd = () => 20000 + Math.floor(Math.random() * 20000);
const PORT = rnd(), NETPORT = rnd(), TPORT = rnd(), T2PORT = rnd();
const procs = [];
let log = "";
const run = (cmd, args, env = {}) => { const p = spawn(cmd, args, { env: { ...process.env, ...env } }); p.stdout.on("data", (d) => (log += d)); p.stderr.on("data", (d) => (log += d)); procs.push(p); return p; };
const done = (code) => { for (const p of procs) p.kill("SIGKILL"); fs.rmSync(dir, { recursive: true, force: true }); process.exit(code); };
process.on("uncaughtException", (e) => { console.error(e, "\n--- log\n" + log); done(1); });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const until = async (f, what, ms = 15000) => { for (const t0 = Date.now(); Date.now() - t0 < ms; await sleep(100)) { try { const v = await f(); if (v) return v; } catch {} } throw new Error("等不到：" + what); };

// 牵线服务、探测服务器都指到不存在的地方：这个测试里一切只靠“知道地址 + 连接码”
const DEAD = "127.0.0.1:9", FP0 = "a".repeat(52);
run("node", ["nas-backend/server.mjs", path.join(dir, "media"), "--port", String(PORT)], {
  DATA_DIR: DATA, HAZEL_NET_BIN: path.join(dir, "hazel-net"), HAZEL_NET_PORT: String(NETPORT), HAZEL_NET_BROKER: DEAD, HAZEL_NET_STUN: "", HAZEL_NET_MAP: "off",
});
const B = `http://127.0.0.1:${PORT}`;
await until(async () => (await fetch(B + "/health")).ok, "服务端启动");
const codeA = JSON.parse(fs.readFileSync(path.join(DATA, "codes.json"), "utf8")).codes[0].code;
const call = (base, p, body, tok, method = "GET") => fetch(base + "/api/edge/request", { method: "POST", headers: tok ? { Authorization: `Bearer ${tok}` } : {},
  body: JSON.stringify({ method, path: p, body: body ? Buffer.from(JSON.stringify(body)).toString("base64") : undefined }) }).then((r) => r.json());
const login = (base, pw) => call(base, "/api/account/loginByPassword", { username: "x", password: pw }, "", "POST");

// 0) 首次设置页：局域网里直接打开能看到管理员连接码；经直连来的请求看不到（它从回环地址转发进来，不能被当成局域网访问）
const fmt = (c) => c.replace(/(.{4})(?=.)/g, "$1-");
assert.ok((await (await fetch(B + "/setup", { headers: { Accept: "text/html" } })).text()).includes(fmt(codeA)), "局域网直接访问 /setup 能看到连接码");
const fp0 = await until(() => fs.existsSync(path.join(DATA, "net", "identity.key")) && execFileSync(path.join(dir, "hazel-nettest"), ["id", "--dir", path.join(DATA, "net")], { encoding: "utf8" }).trim(), "服务器身份生成");
const P0 = rnd();
const t0 = run(path.join(dir, "hazel-nettest"), ["tunnel", "--dir", path.join(dir, "dev0"), "--fp", fp0, "--broker", DEAD, "--broker-fp", FP0, "--listen", `127.0.0.1:${P0}`, "--hint", `127.0.0.1:${NETPORT}`, "--code", codeA]);
await until(async () => (await fetch(`http://127.0.0.1:${P0}/health`)).ok, "管理员设备经直连到达");
const viaT = await (await fetch(`http://127.0.0.1:${P0}/setup`, { headers: { Accept: "text/html" } })).text();
assert.ok(!viaT.includes(fmt(codeA)) && !viaT.includes(codeA), "经直连访问 /setup 看不到管理员连接码");
t0.kill("SIGKILL");

// 1) 局域网里直接访问：/api/net 给出指纹；带设备指纹来问还给配对证明；邀请链接带 f 和 h
let r = await login(B, codeA); assert.equal(r.status, 1); const tokA = r.data.token;
const net = await until(async () => { const j = await (await fetch(`${B}/api/net`, { headers: { Authorization: `Bearer ${tokA}` } })).json(); return j.data.enabled ? j.data : null; }, "远程访问组件启动");
assert.match(net.fp, /^[a-z2-7]{52}$/); assert.equal(net.port, NETPORT); assert.equal(net.proof, undefined, "没给设备指纹就没有证明");
assert.equal((await fetch(`${B}/api/net`)).status, 401, "没登录问不到");
r = await (await fetch(`${B}/k/${tokA}/admin/devices/create?name=${encodeURIComponent("平板")}`)).json();
assert.equal(r.status, 1); const code2 = r.data.code;
assert.ok(r.data.link.includes(`&f=${net.fp}`), "邀请链接带服务器指纹");
assert.ok(r.data.link.includes(`#s=${encodeURIComponent(B)}&`), "局域网里建的邀请，s 是访问用的网址");

// 2) 新设备：只有服务器指纹、地址提示、连接码；牵线服务不存在
const tunnel = (name, port, extra) => run(path.join(dir, "hazel-nettest"), ["tunnel", "--dir", path.join(dir, name), "--fp", net.fp, "--broker", DEAD, "--broker-fp", FP0, "--listen", `127.0.0.1:${port}`, ...extra]);
const t1 = tunnel("dev1", TPORT, ["--hint", `127.0.0.1:${NETPORT}`, "--code", code2]);
const T = `http://127.0.0.1:${TPORT}`;
await until(async () => (await fetch(T + "/health")).ok, "设备经直连到达服务端");
r = await login(T, code2); assert.equal(r.status, 1, "经直连登录"); const tok2 = r.data.token;
r = await call(T, "/api/videos", null, tok2); assert.equal(r.status, 1); assert.equal(r.data.items.length, 1);
assert.ok(r.data.items[0].cover.startsWith(`${T}/k/${tok2}/`), "返回的媒体地址指回设备的本机入口");
// 经直连建的邀请：s 不能是设备的本机入口，换成 hazel:<指纹>
r = await (await fetch(`${T}/k/${tokA}/admin/devices/create?name=${encodeURIComponent("电视")}`)).json();
assert.equal(r.status, 1); assert.ok(r.data.link.includes(`#s=${encodeURIComponent("hazel:" + net.fp)}&`), "经直连建的邀请 s=hazel:<指纹>：" + r.data.link);

// 3) 已登录的设备向服务器要配对证明（不用再输码）：另一台设备凭它连上
const fp3 = execFileSync(path.join(dir, "hazel-nettest"), ["id", "--dir", path.join(dir, "dev3")], { encoding: "utf8" }).trim();
r = await (await fetch(`${B}/api/net?device=${fp3}`, { headers: { Authorization: `Bearer ${tok2}` } })).json();
assert.match(r.data.proof, /^[0-9a-f]{40}$/);
fs.writeFileSync(path.join(dir, "dev3", "pair-" + net.fp), r.data.proof);
tunnel("dev3", T2PORT, ["--hint", `127.0.0.1:${NETPORT}`]);
const T2 = `http://127.0.0.1:${T2PORT}`;
await until(async () => (await fetch(T2 + "/health")).ok, "凭服务器给的证明配对");

// 4) 不知道连接码的设备：连不上
const bad = spawnSync(path.join(dir, "hazel-nettest"), ["tunnel", "--dir", path.join(dir, "dev4"), "--fp", net.fp, "--broker", DEAD, "--broker-fp", FP0, "--hint", `127.0.0.1:${NETPORT}`, "--code", "AAAA-BBBB-CCCC", "--once"], { encoding: "utf8" });
assert.match(bad.stderr, /已连接=false/, "连接码不对连不上：" + bad.stderr);

// 5) 吊销“平板”：它和凭它的证明配对的设备都被断开
r = await (await fetch(`${B}/k/${tokA}/admin/devices`)).json();
const id2 = r.data.devices.find((d) => d.name === "平板").id;
r = await (await fetch(`${B}/k/${tokA}/admin/devices/revoke?id=${id2}`)).json(); assert.equal(r.status, 1);
await until(async () => (await fetch(T + "/health").then((x) => x.status, () => 502)) !== 200, "吊销后直连被断开", 20000);
await until(async () => (await fetch(T2 + "/health").then((x) => x.status, () => 502)) !== 200, "吊销后同一连接码名下的另一台也被断开", 20000);
assert.ok((await fetch(B + "/health")).ok, "服务端本身照常");

// 6) 组件被杀掉：服务端把它拉起来，指纹不变
const pid = execFileSync("pgrep", ["-P", String(procs[0].pid), "hazel-net"], { encoding: "utf8" }).trim().split("\n")[0];
process.kill(Number(pid), "SIGKILL");
const pid2 = await until(() => { const x = spawnSync("pgrep", ["-P", String(procs[0].pid), "hazel-net"], { encoding: "utf8" }).stdout.trim(); return x && x !== pid ? x : ""; }, "组件被重新拉起");
const st = await (await fetch(`${B}/api/net`, { headers: { Authorization: `Bearer ${tokA}` } })).json();
assert.equal(st.data.fp, net.fp);
// 服务端退出：组件跟着退出，不留孤儿进程
procs[0].kill("SIGTERM");
await until(() => spawnSync("kill", ["-0", pid2]).status !== 0, "服务端退出后组件也退出");
console.log("✓ test-net 通过");
done(0);
