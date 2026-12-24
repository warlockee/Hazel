// 分享功能的整套环境：牵线服务 + 服务端 + 网页（同一个地址给出，牵线走 /web 转过去）。
//   node scripts/share-rig/rig.mjs <放 hazel-broker、hazel-net 的目录> <片子目录> [端口] [--stun 地址]
// ROLE=front 只起牵线和网页（公网上那台），ROLE=home 只起服务端（路由器后面，FRONT=ip）；两边用 X 目录交换东西，见 nat.sh
// 起来以后打印一行 JSON：{ site, fp, admin, member, films }
import { spawn, execFileSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import https from "node:https";
import os from "node:os";
import path from "node:path";
import { addDevice } from "../../nas-backend/codes-lib.mjs";
let NEXT = [];

const [bin, media, port = "8090"] = process.argv.slice(2), at = process.argv.indexOf("--stun"), stun = at > 0 ? process.argv[at + 1] : "", P = +port, root = path.resolve(import.meta.dirname, "../..");
const dir = process.env.RIG_DIR || fs.mkdtempSync(path.join(os.tmpdir(), "hz-rig-")), data = path.join(dir, "data"); fs.mkdirSync(data, { recursive: true });
const cf = path.join(data, "codes.json"), admin = addDevice(cf, "主人", { admin: true }).code, member = addDevice(cf, "小明").code;
const log = fs.openSync(path.join(dir, "log"), "a"), kids = [], run = (c, a, env = {}) => { const k = spawn(c, a, { stdio: ["ignore", log, log], env: { ...process.env, ...env } }); kids.push(k); return k; };
process.on("exit", () => kids.forEach((k) => k.kill("SIGKILL"))); for (const s of ["SIGINT", "SIGTERM"]) process.on(s, () => process.exit());
const sleep = (ms) => new Promise((r) => setTimeout(r, ms)), until = async (f) => { for (let i = 0; i < 200; i++) { try { const v = await f(); if (v) return v; } catch {} await sleep(100); } throw new Error("没起来，看 " + dir + "/log"); };
const { ROLE = "", FRONT = "127.0.0.1", X = "" } = process.env;
if (ROLE !== "home") run(path.join(bin, "hazel-broker"), ["--dir", path.join(dir, "id"), "--listen", `${ROLE ? "0.0.0.0" : "127.0.0.1"}:${P + 1}`]);
const bfp = await until(() => (ROLE === "home" ? fs.readFileSync(X + "/bfp", "utf8") : /[a-z2-7]{52}/.exec(fs.readFileSync(path.join(dir, "log"), "utf8"))?.[0]));
if (ROLE === "front") { serve(); fs.writeFileSync(X + "/bfp", bfp); await new Promise(() => {}); }
run("node", [path.join(root, "nas-backend/server.mjs"), media, "--port", String(P + 2)], { DATA_DIR: data, HAZEL_NET_BIN: path.join(bin, process.platform === "win32" ? "hazel-net.exe" : "hazel-net"), HAZEL_NET_PORT: String(P + 3), HAZEL_NET_BROKER: `${FRONT}:${P + 1}`, HAZEL_NET_BROKER_FP: bfp, HAZEL_NET_STUN: stun, HAZEL_NET_MAP: "off" });
const S = `http://127.0.0.1:${P + 2}`, call = async (p, tok, body) => (await fetch(S + "/api/edge/request", { method: "POST", headers: tok ? { Authorization: `Bearer ${tok}` } : {}, body: JSON.stringify({ method: body ? "POST" : "GET", path: p, body: body ? Buffer.from(JSON.stringify(body)).toString("base64") : "" }) })).json();
await until(async () => (await fetch(S + "/health")).ok);
const tok = (await call("/api/account/loginByPassword", "", { username: "x", password: admin })).data.token;
const fp = await until(async () => { const j = await (await fetch(`${S}/api/net`, { headers: { Authorization: `Bearer ${tok}` } })).json(); return j.data.online && j.data.fp; });
const films = Object.fromEntries((await call("/api/videos?size=100", tok)).data.items.map((v) => [v.title, v.id]));
if (ROLE === "home") {
  const m = (await call("/api/account/loginByPassword", "", { username: "x", password: member })).data.token, links = [];
  for (let i = 0; i < 8; i++) links.push((await (await fetch(`${S}/k/${m}/share/new?video=${films.a}&days=1`)).json()).data.link.replace("https://hazel.direct", `http://${FRONT}:${P}`));
  fs.writeFileSync(X + "/links", JSON.stringify(links)); await new Promise(() => {});
}
serve();
console.log(JSON.stringify({ site: `http://localhost:${P}`, api: S, fp, admin, member, films, dir }));
if (process.env.SELF) { // 给 Safari、Firefox：网页自己测、自己换到下一个，结果打印在这里
  const m = (await call("/api/account/loginByPassword", "", { username: "x", password: member })).data.token, all = [];
  for (const [t, extra] of process.env.CASES ? JSON.parse(process.env.CASES) : [["a", ""], ["b", ""], ["a", "&nosw=1"]]) all.push((await (await fetch(`${S}/k/${m}/share/new?video=${films[t]}&days=1`)).json()).data.link.replace("https://hazel.direct", `http://localhost:${P}`).replace("/s/#", `/s/?self=${all.length}${extra}#`));
  NEXT = all; fs.writeFileSync(process.env.SELF, all[0]);
}
function serve() {
const site = path.join(root, "deploy/web/site"), page = { "/s/": "share.html", "/s/web": "share.html", "/s/library": "library.html" }, type = { ".html": "text/html; charset=utf-8", ".js": "application/javascript", ".css": "text/css", ".webp": "image/webp", ".woff2": "font/woff2" };
const csp = /const CSP = "(.*)";/.exec(fs.readFileSync(path.join(root, "deploy/web/worker/worker.mjs"), "utf8"))[1].replace("img-src 'self' data:", "img-src 'self' data: blob:").replace("connect-src 'self'", "connect-src 'self'; media-src 'self' blob:; worker-src 'self'");
http.createServer((q, r) => {
  const u = new URL(q.url, "http://x");
  if (u.pathname === "/web") return void q.pipe(https.request({ host: "127.0.0.1", port: P + 1, path: q.url, method: q.method, rejectUnauthorized: false, headers: { ...q.headers, "cf-connecting-ip": String(Math.random()) } }, (a) => { r.writeHead(a.statusCode, a.headers); a.pipe(r); }).on("error", () => r.writeHead(502).end()));
  if (u.pathname === "/share-config.js") return r.writeHead(200, { "content-type": type[".js"] }).end(`export const SIGNAL = ["/web"]; export const STUN = ${JSON.stringify((process.env.WEB_STUN ?? stun).split(",").filter(Boolean))};`);
  if (u.pathname === "/_self/report") return void (async () => { let b = ""; for await (const c of q) b += c; console.log(b); r.writeHead(200).end(String(process.pid)); })(); // 报的人拿这个认出「已经换了一轮」
  if (u.pathname === "/_self/next") return r.writeHead(200).end(NEXT[+u.searchParams.get("n") + 1] || "");
  if (process.env.SELF && u.pathname === "/share-sw.js") return r.writeHead(200, { "content-type": type[".js"], "content-security-policy": csp }).end(fs.readFileSync(path.join(site, "share-sw.js"), "utf8") + `
{ const r0 = relay; relay = async (e, t, p) => { const at = Date.now(), r = await r0(e, t, p); fetch("/_self/report", { method: "POST", body: "SW " + [t.slice(0, 4), e.clientId ? "有id" : "无id", e.request.headers.get("range"), "→", r.type, r.status, r.headers.get("content-range"), r.headers.get("content-type"), Date.now() - at + "ms", (await self.clients.matchAll({ type: "window" })).length + "页"].join(" ") }); return r; }; }`);
  if (u.pathname === "/_self/nosw.js") return r.writeHead(200, { "content-type": type[".js"] }).end('Object.defineProperty(Navigator.prototype,"serviceWorker",{get:()=>undefined})');
  if (u.pathname === "/_self/old.js") return r.writeHead(200, { "content-type": type[".js"] }).end('delete window.ManagedMediaSource;delete window.MediaSource');
  if (u.pathname === "/_self/test.js") return r.writeHead(200, { "content-type": type[".js"] }).end(fs.readFileSync(path.join(root, "scripts/share-rig/self.js")));
  if (u.searchParams.has("self") && page[u.pathname]) return r.writeHead(200, { "content-type": type[".html"], "content-security-policy": csp }).end(fs.readFileSync(path.join(site, page[u.pathname]), "utf8").replace("<head>", "<head>" + ["nosw", "old"].filter((x) => u.searchParams.has(x)).map((x) => `<script src="/_self/${x}.js"></script>`).join("")).replace("</body>", '<script type="module" src="/_self/test.js"></script></body>'));
  const f = path.join(site, page[u.pathname] || path.normalize(u.pathname));
  fs.readFile(f, (e, b) => (e ? r.writeHead(404).end() : r.writeHead(200, { "content-type": type[path.extname(f)] || "application/octet-stream", "cache-control": "no-cache", "content-security-policy": csp }).end(b)));
}).listen(P);
}
