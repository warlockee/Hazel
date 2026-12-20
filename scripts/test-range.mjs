// 服务端按 Range 给原文件（/media/file/）：任意一段取到的字节和磁盘上的一致。
// App 取数据是一小块一小块、同时十几个请求地要（见 flutter_proto/lib/netproxy.dart 的「分块取」），这条路上的每个字节都得对。
// 需要 ffmpeg。
import { spawn, execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const dir = fs.mkdtempSync(path.join(os.tmpdir(), "hazel-range-"));
fs.mkdirSync(path.join(dir, "media", "片"), { recursive: true });
const src = path.join(dir, "media", "片", "a.mkv");
// 几 MB 的 MKV（噪点画面压不动，体积够大）：比「头一截 64KB」「一截 1MB」都大，各种边界都走得到
execFileSync("ffmpeg", ["-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24", "-f", "lavfi", "-i", "sine=frequency=330", "-t", "8",
  "-vf", "noise=alls=60:allf=t", "-c:v", "libx264", "-preset", "ultrafast", "-crf", "12", "-c:a", "aac", src]);
const disk = fs.readFileSync(src);
assert.ok(disk.length > 2.5 * 1024 * 1024, `样片要比 2.5MB 大：${disk.length}`);
const PORT = 19700 + Math.floor(Math.random() * 90);
const env = { ...process.env, PORT: String(PORT), MEDIA_DIR: path.join(dir, "media"), CACHE_DIR: path.join(dir, "cache") };
delete env.HAZEL_TOKEN; delete env.HAZEL_CODES; delete env.DATA_DIR;
const srv = spawn("node", ["nas-backend/server.mjs"], { env, stdio: ["ignore", "pipe", "pipe"] });
let log = ""; srv.stdout.on("data", (d) => (log += d)); srv.stderr.on("data", (d) => (log += d));
const done = (code) => { srv.kill("SIGTERM"); setTimeout(() => { srv.kill("SIGKILL"); fs.rmSync(dir, { recursive: true, force: true }); process.exit(code); }, 300); };
process.on("uncaughtException", (e) => { console.error(e, "\n--- server log\n" + log.split("\n").filter((l) => !/服务器地址|确切的服务器地址/.test(l)).join("\n")); done(1); });
const B = `http://127.0.0.1:${PORT}`;
const api = (p) => fetch(B + "/api/edge/request", { method: "POST", body: JSON.stringify({ method: "GET", path: p, body: "", content_type: "" }) }).then((r) => r.json());
for (let i = 0; i < 100; i++) { try { if ((await fetch(B + "/health")).ok) break; } catch {} await new Promise((r) => setTimeout(r, 100)); }

const list = await api("/api/videos?page=1&size=5");
// 自带播放内核的客户端（App）用的地址：/media/file/<编号>/<第几集>.<扩展名>，就是原文件
const url = `${B}/media/file/${list.data.items.find((v) => v.title === "a").id}/1.mkv`;
const get = async (range) => { const r = await fetch(url, { headers: range ? { range } : {} }); return { r, buf: Buffer.from(await r.arrayBuffer()) }; };

const whole = await get();
assert.equal(whole.r.status, 200); assert.ok(whole.buf.equals(disk), "不带 Range：整个文件一致");
const n = disk.length;
const cases = [[0, n - 1], [0, 0], [n - 1, n - 1], [0, 65535], [0, 65536], [0, 131071], [0, 131072], [1, 131072], [65535, 65537], [100, 1048575 + 100], [100, 1048576 + 100], [n - 131072, n - 1]];
for (let i = 0; i < 150; i++) { const a = Math.floor(Math.random() * n); cases.push([a, Math.min(n - 1, a + Math.floor(Math.random() * (i % 3 ? 40000 : 1500000)))]); }
for (const [a, b] of cases) {
  const { r, buf } = await get(`bytes=${a}-${b}`);
  assert.equal(r.status, 206); assert.equal(r.headers.get("content-range"), `bytes ${a}-${b}/${n}`);
  assert.ok(buf.equals(disk.subarray(a, b + 1)), `Range ${a}-${b} 取到的字节不一致`);
}
for (const a of [0, 1, 65536, n - 70000, n - 1]) { const { r, buf } = await get(`bytes=${a}-`); assert.equal(r.status, 206); assert.ok(buf.equals(disk.subarray(a)), `Range ${a}- 不一致`); }
{ const { r, buf } = await get("bytes=-70000"); assert.equal(r.status, 206); assert.ok(buf.equals(disk.subarray(n - 70000)), "最后 70000 字节不一致"); }
{ const { r } = await get(`bytes=${n}-`); assert.equal(r.status, 416); }
// 十几个小块同时要（App 跳转后的头一批）：各拿各的，互不串
const many = await Promise.all(Array.from({ length: 16 }, (_, k) => get(`bytes=${1000000 + k * 12288}-${1000000 + (k + 1) * 12288 - 1}`)));
many.forEach(({ buf }, k) => assert.ok(buf.equals(disk.subarray(1000000 + k * 12288, 1000000 + (k + 1) * 12288)), `同时要的第 ${k} 块不一致`));
// 取到一半就断开：服务端不受影响，接着要别的照样给
await new Promise((ok) => { const u = new URL(url); const q = spawn("curl", ["-s", "-o", "/dev/null", "--max-time", "0.05", "--limit-rate", "20k", u.href]); q.on("exit", ok); });
assert.ok((await get("bytes=5-99999")).buf.equals(disk.subarray(5, 100000)), "中途断开一个请求以后，别的请求照常");
console.log(`✓ range：${cases.length + 8} 种范围逐字节一致（含 64KB / 1MB 边界）、16 路同时取不串、中途断开不影响后面`);
done(0);
