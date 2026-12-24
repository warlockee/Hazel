#!/usr/bin/env node
// 重排 MP4（nas-backend/weave.mjs）：离得远的才动；重排后每一帧的内容和时间都和原文件一样；按 Range 取前后一致；
// 顺着读一遍，声音和画面始终挨着。
import assert from "node:assert/strict"; import http from "node:http"; import fs from "node:fs"; import os from "node:os"; import path from "node:path";
import { execFileSync } from "node:child_process";
import { sendWeave, weave } from "../nas-backend/weave.mjs";
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "hazel-weave-")), ff = (...a) => execFileSync("ffmpeg", ["-v", "error", ...a], { maxBuffer: 1 << 28 }), src = path.join(dir, "a.mp4"), bad = path.join(dir, "bad.mp4");
process.on("exit", () => fs.rmSync(dir, { recursive: true, force: true }));
// 两条音轨、有 B 帧和剪辑表
ff("-f", "lavfi", "-i", "testsrc2=s=640x360:r=30", "-f", "lavfi", "-i", "sine=f=440", "-f", "lavfi", "-i", "sine=f=880", "-t", "60", "-map", "0", "-map", "1", "-map", "2", "-c:v", "libx264", "-preset", "veryfast", "-b:v", "6M", "-bf", "2", "-g", "60", "-c:a", "aac", src);
let cur = null; const srv = http.createServer((q, r) => sendWeave(q, r, cur)).listen(0); await new Promise((r) => srv.once("listening", r)); const url = `http://127.0.0.1:${srv.address().port}/a.mp4`;
const all = async (h) => Buffer.from(await (await fetch(url, h ? { headers: { range: h } } : {})).arrayBuffer());
const packets = (f) => execFileSync("ffprobe", ["-v", "error", "-show_entries", "packet=stream_index,pts_time,dts_time,flags,data_hash", "-show_data_hash", "CRC32", "-of", "csv=p=0", f], { encoding: "utf8", maxBuffer: 1 << 28 }).split("\n").filter(Boolean).sort().join("\n");
assert.equal(await weave(src), null, "正常交错的不动");
// 造一部先放完画面、再放声音的
cur = await weave(src, { slice: 1e9, far: 0 }); assert.ok(cur); fs.writeFileSync(bad, await all()); assert.equal(packets(bad), packets(src), "造出来的片子内容没变");
cur = await weave(bad); assert.ok(cur, "离得远的要重排"); const got = await all(), out = path.join(dir, "out.mp4"); fs.writeFileSync(out, got);
assert.equal(got.length, cur.size); assert.equal(packets(out), packets(src), "每一帧的内容和时间都一样"); assert.equal(await weave(out), null, "重排过的就是正常的了");
ff("-xerror", "-i", out, "-f", "null", "-");
for (let i = 0; i < 300; i++) { const a = Math.floor(Math.random() * got.length), b = Math.min(got.length - 1, a + Math.floor(Math.random() * 3e6)), h = i % 9 === 0 ? `bytes=${a}-` : i % 10 === 0 ? `bytes=-${got.length - a}` : `bytes=${a}-${b}`; assert.ok((await all(h)).equals(got.subarray(a, i % 9 === 0 || i % 10 === 0 ? undefined : b + 1)), h); }
assert.equal((await fetch(url, { headers: { range: `bytes=${got.length}-` } })).status, 416);
assert.ok(cur.keys.length >= 29 && Math.abs(cur.keys[1] - 2) < 0.1, "关键帧时刻");
srv.close(); console.log("✓ test-weave 通过"); process.exit(0);
