// 分享功能的整套环境：牵线服务 + 服务端 + 网页（同一个地址给出，牵线走 /web 转过去）。
//   node scripts/share-rig/rig.mjs <放 hazel-broker、hazel-net 的目录> <片子目录> [端口] [--stun 地址]
// 起来以后打印一行 JSON：{ site, fp, admin, member, films }
import { spawn, execFileSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import https from "node:https";
import os from "node:os";
import path from "node:path";
import { addDevice } from "../../nas-backend/codes-lib.mjs";

const [bin, media, port = "8090"] = process.argv.slice(2), at = process.argv.indexOf("--stun"), stun = at > 0 ? process.argv[at + 1] : "", P = +port, root = path.resolve(import.meta.dirname, "../..");
const dir = process.env.RIG_DIR || fs.mkdtempSync(path.join(os.tmpdir(), "hz-rig-")), data = path.join(dir, "data"); fs.mkdirSync(data, { recursive: true });
const cf = path.join(data, "codes.json"), admin = addDevice(cf, "主人", { admin: true }).code, member = addDevice(cf, "小明").code;
const log = fs.openSync(path.join(dir, "log"), "a"), kids = [], run = (c, a, env = {}) => { const k = spawn(c, a, { stdio: ["ignore", log, log], env: { ...process.env, ...env } }); kids.push(k); return k; };
process.on("exit", () => kids.forEach((k) => k.kill("SIGKILL"))); for (const s of ["SIGINT", "SIGTERM"]) process.on(s, () => process.exit());
const sleep = (ms) => new Promise((r) => setTimeout(r, ms)), until = async (f) => { for (let i = 0; i < 200; i++) { try { const v = await f(); if (v) return v; } catch {} await sleep(100); } throw new Error("没起来，看 " + dir + "/log"); };
run(path.join(bin, "hazel-broker"), ["--dir", path.join(dir, "id"), "--listen", `127.0.0.1:${P + 1}`]);
const bfp = await until(() => /[a-z2-7]{52}/.exec(fs.readFileSync(path.join(dir, "log"), "utf8"))?.[0]);
run("node", [path.join(root, "nas-backend/server.mjs"), media, "--port", String(P + 2)], { DATA_DIR: data, HAZEL_NET_BIN: path.join(bin, "hazel-net"), HAZEL_NET_PORT: String(P + 3), HAZEL_NET_BROKER: `127.0.0.1:${P + 1}`, HAZEL_NET_BROKER_FP: bfp, HAZEL_NET_STUN: stun, HAZEL_NET_MAP: "off" });
const S = `http://127.0.0.1:${P + 2}`, call = async (p, tok, body) => (await fetch(S + "/api/edge/request", { method: "POST", headers: tok ? { Authorization: `Bearer ${tok}` } : {}, body: JSON.stringify({ method: body ? "POST" : "GET", path: p, body: body ? Buffer.from(JSON.stringify(body)).toString("base64") : "" }) })).json();
await until(async () => (await fetch(S + "/health")).ok);
const tok = (await call("/api/account/loginByPassword", "", { username: "x", password: admin })).data.token;
const fp = await until(async () => { const j = await (await fetch(`${S}/api/net`, { headers: { Authorization: `Bearer ${tok}` } })).json(); return j.data.online && j.data.fp; });
const films = Object.fromEntries((await call("/api/videos?size=100", tok)).data.items.map((v) => [v.title, v.id]));
const site = path.join(root, "deploy/web/site"), page = { "/s/": "share.html", "/s/library": "library.html" }, type = { ".html": "text/html; charset=utf-8", ".js": "application/javascript", ".css": "text/css", ".webp": "image/webp", ".woff2": "font/woff2" };
const csp = /const CSP = "(.*)";/.exec(fs.readFileSync(path.join(root, "deploy/web/worker/worker.mjs"), "utf8"))[1].replace("img-src 'self' data:", "img-src 'self' data: blob:").replace("connect-src 'self'", "connect-src 'self'; media-src 'self' blob:; worker-src 'self'");
http.createServer((q, r) => {
  const u = new URL(q.url, "http://x");
  if (u.pathname === "/web") return void q.pipe(https.request({ host: "127.0.0.1", port: P + 1, path: q.url, method: q.method, rejectUnauthorized: false, headers: { ...q.headers, "cf-connecting-ip": String(Math.random()) } }, (a) => { r.writeHead(a.statusCode, a.headers); a.pipe(r); }).on("error", () => r.writeHead(502).end()));
  if (u.pathname === "/share-config.js") return r.writeHead(200, { "content-type": type[".js"] }).end(`export const SIGNAL = ""; export const STUN = ${JSON.stringify((process.env.WEB_STUN ?? stun).split(",").filter(Boolean))};`);
  const f = path.join(site, page[u.pathname] || path.normalize(u.pathname));
  fs.readFile(f, (e, b) => (e ? r.writeHead(404).end() : r.writeHead(200, { "content-type": type[path.extname(f)] || "application/octet-stream", "cache-control": "no-cache", "content-security-policy": csp }).end(b)));
}).listen(P);
console.log(JSON.stringify({ site: `http://localhost:${P}`, api: S, fp, admin, member, films, dir }));
