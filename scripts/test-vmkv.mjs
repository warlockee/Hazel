#!/usr/bin/env node
// 虚拟 MKV（nas-backend/vmkv.mjs）：按 Range 取的字节前后一致、每一帧（内容和显示时间）和原文件一样、
// 起播只要 1 次请求、跳到中间也只要 1 次请求、来回跳着读不会多出请求也不会漏帧。
import http from "node:http"; import fs from "node:fs"; import os from "node:os"; import path from "node:path";
import { execFileSync, execFile } from "node:child_process";
import { vmkvPlan, sendVmkv } from "../nas-backend/vmkv.mjs";
import { sendWeave, weave } from "../nas-backend/weave.mjs";
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "hazel-vmkv-"));
const fail = (m) => { console.error("✗ " + m); process.exit(1); };
const run = (bin, args) => new Promise((res) => execFile(bin, args, { maxBuffer: 256e6 }, (err, stdout, stderr) => res({ err, stdout, stderr })));
const gen = (name, extra, v = ["-c:v", "libx264", "-preset", "veryfast", "-bf", "2", "-g", "50"], a = ["-c:a", "aac"]) => {
  const f = path.join(dir, name);
  execFileSync("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "testsrc2=s=320x180:r=30", "-f", "lavfi", "-i", "sine=f=440", "-t", "60", ...v, ...a, ...extra, f]);
  return f;
};
const cases = {
  "索引在末尾": gen("end.mp4", []), "索引在开头": gen("fast.mp4", ["-movflags", "faststart"]), "mov": gen("a.mov", []),
  "HEVC + AC3": gen("hevc.mp4", ["-tag:v", "hvc1"], ["-c:v", "libx265", "-preset", "ultrafast", "-x265-params", "log-level=error:keyint=50"], ["-c:a", "ac3"]),
  "MP3": gen("mp3.mp4", [], undefined, ["-c:a", "libmp3lame"]),
};
// 声音和画面在文件里离得很远的（先放完画面再放声音）：要按时间重排，播放器一路顺着读就行，请求次数和正常的片子一样
{
  const near = gen("near.mp4", ["-s", "640x360", "-b:v", "3M"]), far = path.join(dir, "far.mp4");
  const plan = await weave(near, { slice: 1e9, far: 0 });
  const one = http.createServer((q, r) => sendWeave(q, r, plan)).listen(0); await new Promise((r) => one.once("listening", r));
  fs.writeFileSync(far, Buffer.from(await (await fetch(`http://127.0.0.1:${one.address().port}/`)).arrayBuffer())); one.close();
  const p = await vmkvPlan(far, "far-check");
  if (!p?.byTime) fail("音画离得远的没有按时间重排");
  let v = 0, worst = 0; for (let i = 0; i < p.sOff.length; i++) if (p.sTrk[i] === 1) v = p.sMs[i]; else worst = Math.max(worst, Math.abs(p.sMs[i] - v));
  if (worst > 200) fail(`重排之后声音还是离画面 ${worst} 毫秒`);
  if ((await vmkvPlan(near, "near-check")).byTime) fail("正常交错的不该重排");
  cases["音画离得远"] = far;
}
// 已经是分片的、编码不认识的不该处理（服务端会改给原文件）
if (await vmkvPlan(gen("frag.mp4", ["-movflags", "frag_keyframe+empty_moov"]), "frag")) fail("已经分片的文件不该处理");
if (await vmkvPlan(gen("m4v.mp4", [], ["-c:v", "mpeg4"]), "m4v")) fail("不认识的视频编码不该处理");
let cur = null, gets = 0;
const srv = http.createServer((q, r) => { gets++; sendVmkv(q, r, cur); }).listen(0);
await new Promise((r) => srv.once("listening", r));
const url = `http://127.0.0.1:${srv.address().port}/v.mkv`;
// 每一包：哪条流、显示时间（毫秒）、大小、内容的校验和。原文件里显示时间小于 0 的（音频预卷）虚拟文件不带
const packets = async (f, ...opt) => (await run("ffprobe", ["-v", "error", ...opt, "-show_entries", "packet=stream_index,pts_time,size,data_hash", "-show_data_hash", "CRC32", "-of", "csv=p=0", f])).stdout
  .split("\n").map((l) => l.split(",")).filter((c) => c.length >= 4 && +c[1] > -0.0004).map((c) => `${c[0]},${Math.round(c[1] * 1000)},${c[2]},${c[3]}`).sort();
const decoded = async (f, ss) => (await run("ffmpeg", ["-v", "error", ...(ss ? ["-ss", String(ss)] : []), "-i", f, "-frames:v", "5", "-an", "-f", "framemd5", "-"])).stdout.split("\n").filter((l) => /^\d/.test(l)).map((l) => l.split(",").pop().trim()).join(" ");
for (const [name, src] of Object.entries(cases)) {
  const plan = cur = await vmkvPlan(src, name);
  if (!plan) fail(`${name}：没有生成方案`);
  const full = Buffer.from(await (await fetch(url)).arrayBuffer());
  if (full.length !== plan.size) fail(`${name}：大小对不上`);
  for (let i = 0; i < 200; i++) {
    const a = Math.floor(Math.random() * full.length), b = Math.min(full.length - 1, a + Math.floor(Math.random() * 300000));
    const [hdr, e] = i % 10 === 0 ? [`bytes=-${full.length - a}`, full.length - 1] : i % 7 === 0 ? [`bytes=${a}-`, full.length - 1] : [`bytes=${a}-${b}`, b];
    const got = Buffer.from(await (await fetch(url, { headers: { range: hdr } })).arrayBuffer());
    if (!got.equals(full.subarray(a, e + 1))) fail(`${name}：Range ${hdr} 取到的字节不一致`);
  }
  const [A, B] = [await packets(url), await packets(src)];
  if (B.length < 1000 || A.join("\n") !== B.join("\n")) { const i = A.findIndex((l, k) => l !== B[k]); fail(`${name}：帧和原文件不一样（${A.length} 对 ${B.length} 包，第一处不同：\n  虚拟 ${A[i]}\n  原片 ${B[i]}）`); }
  for (const ss of [0, 31.4]) if ((await decoded(url, ss)) !== (await decoded(src, ss))) fail(`${name}：从 ${ss} 秒解出来的画面和原文件不一样`);
  const info = JSON.parse((await run("ffprobe", ["-v", "error", "-show_entries", "format=duration", "-of", "json", url])).stdout);
  if (Math.abs(info.format.duration - 60) > 0.2) fail(`${name}：时长 ${info.format.duration}`);
  gets = 0; await run("ffmpeg", ["-v", "error", "-i", url, "-frames:v", "1", "-f", "null", "-"]);
  if (gets !== 1) fail(`${name}：起播用了 ${gets} 次请求，应该是 1 次`);
  gets = 0; await run("ffmpeg", ["-v", "error", "-ss", "45", "-i", url, "-frames:v", "1", "-f", "null", "-"]);
  if (gets > 2) fail(`${name}：打开并跳到 45 秒用了 ${gets} 次请求，应该不超过 2 次`);
  // 来回跳：40 秒 → 回到 10 秒 → 25 秒，每处读 4 秒。请求不超过「打开 + 3 次跳转」，每处的帧一帧不少
  gets = 0;
  const hop = await packets(url, "-select_streams", "v", "-read_intervals", "40%+4,10%+4,25%+4");
  const want = B.filter((l) => l[0] === "0").map((l) => +l.split(",")[1]);
  const got = new Set(hop.map((l) => +l.split(",")[1]));
  for (const t of [40, 10, 25]) { const miss = want.filter((ms) => ms >= t * 1000 + 100 && ms < (t + 1.8) * 1000 && !got.has(ms)); if (miss.length) fail(`${name}：跳到 ${t} 秒后漏了 ${miss.length} 帧`); }
  if (gets > 4) fail(`${name}：来回跳三次用了 ${gets} 次请求，应该不超过 4 次`);
  console.log(`  ${name}：${plan.nf} 个 Cluster，开头 ${plan.head.length} 字节，比原文件大 ${((plan.size / fs.statSync(src).size - 1) * 100).toFixed(2)}%`);
}
srv.close(); fs.rmSync(dir, { recursive: true, force: true });
console.log("✓ vmkv：Range 一致、每一帧一致、起播 1 次请求、跳转 1 次请求、来回跳不多请求不漏帧");
