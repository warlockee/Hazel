#!/usr/bin/env node
// 「分片索引」的虚拟文件（nas-backend/vfrag.mjs）：按 Range 取的字节前后一致、解出来的每一帧（内容和时间戳）和原文件一样、
// 起播只要 1 次请求且只下很少的字节、跳到中间也只要 1 次请求。
import http from "node:http"; import fs from "node:fs"; import os from "node:os"; import path from "node:path";
import { execFileSync, execFile } from "node:child_process";
import { vfragPlan, sendVfrag } from "../nas-backend/vfrag.mjs";
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "hazel-vfrag-"));
const fail = (m) => { console.error("✗ " + m); process.exit(1); };
const run = (bin, args) => new Promise((res) => execFile(bin, args, { maxBuffer: 256e6 }, (err, stdout, stderr) => res({ err, stdout, stderr })));
const gen = (name, extra) => { const f = path.join(dir, name); execFileSync("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "testsrc2=s=320x180:r=30", "-f", "lavfi", "-i", "sine=f=440", "-t", "60", "-c:v", "libx264", "-preset", "veryfast", "-bf", "2", "-g", "50", "-c:a", "aac", ...extra, f]); return f; };
const cases = { "索引在末尾": gen("end.mp4", []), "索引在开头": gen("fast.mp4", ["-movflags", "faststart"]), "mov": gen("a.mov", []) };
// 已经是分片的文件不该处理
if (await vfragPlan(gen("frag.mp4", ["-movflags", "frag_keyframe+empty_moov"]), "frag")) fail("已经分片的文件不该处理");
let cur = null;
const srv = http.createServer((q, r) => sendVfrag(q, r, cur, "video/mp4")).listen(0);
await new Promise((r) => srv.once("listening", r));
const url = `http://127.0.0.1:${srv.address().port}/v.mp4`;
// 每一帧：哪条流、解码 / 显示时间、大小、内容的校验和（时长不比：原文件按剪辑表把最后一个音频包截短十几个采样，分片形式不截）
const frames = async (f) => (await run("ffmpeg", ["-v", "error", "-i", f, "-map", "0:v:0", "-map", "0:a:0", "-c", "copy", "-f", "framecrc", "-"])).stdout.split("\n").filter((l) => /^\d/.test(l)).map((l) => l.replace(/\s+/g, "").replace(/,F=0x[0-9a-f]+/i, "").split(",")).map((c) => [c[0], c[1], c[2], c[4], c[5]].join(",")).sort().join("\n");
const decoded = async (f, ss) => (await run("ffmpeg", ["-v", "error", ...(ss ? ["-ss", String(ss)] : []), "-i", f, "-frames:v", "5", "-an", "-f", "framemd5", "-"])).stdout.split("\n").filter((l) => /^\d/.test(l)).map((l) => l.split(",").pop().trim()).join(" ");
for (const [name, src] of Object.entries(cases)) {
  const plan = cur = await vfragPlan(src, name);
  if (!plan) fail(`${name}：没有生成方案`);
  const full = Buffer.from(await (await fetch(url)).arrayBuffer());
  if (full.length !== plan.size) fail(`${name}：大小对不上`);
  for (let i = 0; i < 200; i++) {
    const a = Math.floor(Math.random() * full.length), b = Math.min(full.length - 1, a + Math.floor(Math.random() * 300000));
    const [hdr, e] = i % 10 === 0 ? [`bytes=-${full.length - a}`, full.length - 1] : i % 7 === 0 ? [`bytes=${a}-`, full.length - 1] : [`bytes=${a}-${b}`, b];
    const got = Buffer.from(await (await fetch(url, { headers: { range: hdr } })).arrayBuffer());
    if (!got.equals(full.subarray(a, e + 1))) fail(`${name}：Range ${hdr} 取到的字节不一致`);
  }
  const [a, b] = [await frames(url), await frames(src)];
  if (!b.includes(",") || a !== b) {
    const A = a.split("\n"), B = b.split("\n"); const i = A.findIndex((l, k) => l !== B[k]);
    fail(`${name}：帧和原文件不一样（${A.length} 对 ${B.length} 帧，第一处不同：\n  虚拟 ${A[i]}\n  原片 ${B[i]}）`);
  }
  for (const ss of [0, 31.4]) if ((await decoded(url, ss)) !== (await decoded(src, ss))) fail(`${name}：从 ${ss} 秒解出来的画面和原文件不一样`);
  const open = (await run("ffmpeg", ["-v", "debug", "-i", url, "-frames:v", "1", "-f", "null", "-"])).stderr;
  const gets = (open.match(/request: GET/g) || []).length;
  if (gets !== 1) fail(`${name}：起播用了 ${gets} 次请求，应该是 1 次`);
  const seek = ((await run("ffmpeg", ["-v", "debug", "-ss", "45", "-i", url, "-frames:v", "1", "-f", "null", "-"])).stderr.match(/request: GET/g) || []).length;
  if (seek > 2) fail(`${name}：打开并跳到 45 秒用了 ${seek} 次请求，应该不超过 2 次`);
  console.log(`  ${name}：${plan.nf} 个分片，开头 ${plan.head.length} 字节，比原文件大 ${((plan.size / fs.statSync(src).size - 1) * 100).toFixed(2)}%`);
}
srv.close(); fs.rmSync(dir, { recursive: true, force: true });
console.log("✓ vfrag：Range 一致、每一帧一致、起播 1 次请求、跳转不超过 2 次请求");
