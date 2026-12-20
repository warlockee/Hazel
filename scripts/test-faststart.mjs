#!/usr/bin/env node
// 「索引挪到开头」的虚拟文件（nas-backend/faststart.mjs）：按 Range 取的字节前后一致、解码出来的画面和原文件一样、起播只要 1 次请求。
import http from "node:http"; import fs from "node:fs"; import os from "node:os"; import path from "node:path";
import { execFileSync, spawnSync } from "node:child_process";
import { faststartPlan, sendParts } from "../nas-backend/faststart.mjs";
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "hazel-faststart-"));
const src = path.join(dir, "a.mp4"), fast = path.join(dir, "fast.mp4");
execFileSync("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "testsrc2=s=320x180:r=30", "-f", "lavfi", "-i", "sine=f=440", "-t", "30", "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "aac", src]);
execFileSync("ffmpeg", ["-v", "error", "-i", src, "-c", "copy", "-movflags", "faststart", fast]);
const fail = (m) => { console.error("✗ " + m); process.exit(1); };
if (await faststartPlan(fast, "fast", path.join(dir, "c"))) fail("索引已经在开头的文件不该处理");
const plan = await faststartPlan(src, "a", path.join(dir, "c"));
if (!plan || plan.size !== fs.statSync(src).size) fail("没有生成方案 / 大小不对");
const srv = http.createServer((q, r) => sendParts(q, r, plan, "video/mp4")).listen(0);
await new Promise((r) => srv.once("listening", r));
const url = `http://127.0.0.1:${srv.address().port}/a.mp4`;
const full = Buffer.from(await (await fetch(url)).arrayBuffer());
for (let i = 0; i < 200; i++) {
  const a = Math.floor(Math.random() * full.length), b = Math.min(full.length - 1, a + Math.floor(Math.random() * 100000));
  const [hdr, e] = i % 10 === 0 ? [`bytes=-${full.length - a}`, full.length - 1] : i % 7 === 0 ? [`bytes=${a}-`, full.length - 1] : [`bytes=${a}-${b}`, b];
  const got = Buffer.from(await (await fetch(url, { headers: { range: hdr } })).arrayBuffer());
  if (!got.equals(full.subarray(a, e + 1))) fail(`Range ${hdr} 取到的字节不一致`);
}
// 子进程要异步跑：同步等的话本进程的 HTTP 服务没法响应
const run = (args) => new Promise((res) => { import("node:child_process").then(({ execFile }) => execFile("ffmpeg", args, { maxBuffer: 64e6 }, (err, stdout, stderr) => res({ err, stdout, stderr }))); });
const md5 = async (f) => (await run(["-v", "error", "-i", f, "-f", "framemd5", "-"])).stdout;
if ((await md5(url)) !== (await md5(src)) || !(await md5(src)).includes(",")) fail("解码出来的画面和原文件不一样");
const gets = ((await run(["-v", "debug", "-i", url, "-frames:v", "1", "-f", "null", "-"])).stderr.match(/request: GET/g) || []).length;
if (gets !== 1) fail(`起播用了 ${gets} 次请求，应该是 1 次`);
// 重启后从磁盘缓存恢复
const again = (await import("../nas-backend/faststart.mjs?x")).faststartPlan;
if ((await again(src, "a", path.join(dir, "c")))?.size !== plan.size) fail("从缓存恢复的方案不对");
srv.close(); fs.rmSync(dir, { recursive: true, force: true });
console.log("✓ faststart：Range 一致、画面一致、起播 1 次请求");
