// 提前备片：不能给原文件的片子（老容器、手机硬解不了的编码），服务器空闲时备成一个 MP4；
// 备好以后列表里直接带播放地址（/media/pfile/…），和普通 MP4 一样走虚拟 MKV。
// 需要 ffmpeg / ffprobe。
import { spawn, execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const dir = fs.mkdtempSync(path.join(os.tmpdir(), "hazel-prep-"));
const lib = path.join(dir, "media", "片");
fs.mkdirSync(lib, { recursive: true });
const gen = (out, ...codec) => execFileSync("ffmpeg", ["-y", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=320x180:rate=25", "-f", "lavfi", "-i", "sine=frequency=330", "-t", "40", ...codec, path.join(lib, out)]);
gen("old.avi", "-c:v", "mpeg4", "-q:v", "9", "-c:a", "mp2", "-b:a", "64k");                       // 要转码
gen("tape.ts", "-c:v", "libx264", "-preset", "veryfast", "-g", "100", "-pix_fmt", "yuv420p", "-c:a", "aac");   // 只换容器
gen("plain.mp4", "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p", "-c:a", "aac");  // 本来就能直接给
const PORT = 19800 + Math.floor(Math.random() * 90);
const env = { ...process.env, PORT: String(PORT), MEDIA_DIR: path.join(dir, "media"), CACHE_DIR: path.join(dir, "cache") };
delete env.HAZEL_TOKEN; delete env.HAZEL_CODES; delete env.DATA_DIR;
const srv = spawn("node", ["nas-backend/server.mjs"], { env, stdio: ["ignore", "pipe", "pipe"] });
let log = ""; srv.stdout.on("data", (d) => (log += d)); srv.stderr.on("data", (d) => (log += d));
const done = (code) => { srv.kill("SIGTERM"); setTimeout(() => { srv.kill("SIGKILL"); fs.rmSync(dir, { recursive: true, force: true }); process.exit(code); }, 300); };
process.on("uncaughtException", (e) => { console.error(e, "\n--- server log\n" + log); done(1); });
const B = `http://127.0.0.1:${PORT}`;
const api = (p) => fetch(B + "/api/edge/request", { method: "POST", body: JSON.stringify({ method: "GET", path: p, body: "", content_type: "" }) }).then((r) => r.json());
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
for (let i = 0; i < 100; i++) { try { if ((await fetch(B + "/health")).ok) break; } catch {} await sleep(100); }
const items = async () => Object.fromEntries((await api("/api/videos?page=1&size=10")).data.items.map((v) => [v.title, v]));

let it = await items();
for (let i = 0; i < 60 && !it.plain.play_path; i++) { await sleep(500); it = await items(); }   // 等后台读完片长 / 编码
assert.match(it.plain.play_path || "", /^\/media\/vfile\/\d+\/1\.mp4$/, "普通 MP4 列表里就带播放地址");
// 还没备好：没有直接地址，点播照旧现场转 HLS
if (!it.old.play_path) assert.match((await api(`/api/videos/${it.old.id}/play?ep=1&raw=1`)).data.video_url, /index\.m3u8$/, "没备好时走 HLS");
for (let i = 0; i < 120 && !(it.old.play_path && it.tape.play_path); i++) { await sleep(1000); it = await items(); }
assert.match(it.old.play_path || "", /^\/media\/pfile\/\d+\/1-[0-9a-f]{10}\.mp4$/, "转码的备好了：" + log.slice(-400));
assert.match(it.tape.play_path || "", /^\/media\/pfile\//, "换容器的备好了");
assert.equal((await api(`/api/videos/${it.old.id}/play?ep=1&raw=1`)).data.video_url, B + it.old.play_path, "点播给的也是备好的那份");
assert.match((await api(`/api/videos/${it.old.id}/play?ep=1`)).data.video_url, /index\.m3u8$/, "不带 raw=1 的客户端照旧 HLS");

const probe = (url, ...a) => execFileSync("ffprobe", ["-v", "error", ...a, url], { maxBuffer: 64e6 }).toString();
for (const [name, gop] of [["old", 2.05], ["tape", 4.05]]) {
  const url = B + it[name].play_path;
  const fmt = JSON.parse(probe(url, "-show_entries", "format=duration:stream=codec_name", "-of", "json"));
  assert.ok(Math.abs(fmt.format.duration - 40) < 0.5, `${name} 时长 ${fmt.format.duration}`);
  assert.deepEqual(fmt.streams.map((s) => s.codec_name), ["h264", "aac"], `${name} 是 H.264 + AAC`);
  const keys = probe(url, "-select_streams", "v", "-show_entries", "packet=pts_time,flags", "-of", "csv=p=0").trim().split("\n").filter((l) => /,K/.test(l)).map(parseFloat).sort((x, y) => x - y);
  assert.ok(keys.length > 5, `${name} 关键帧 ${keys.length} 个`);
  const gap = Math.max(...keys.slice(1).map((t, i) => t - keys[i]));
  assert.ok(gap <= gop, `${name} 关键帧间隔 ${gap} 秒`);
  const head = await fetch(url, { headers: { Range: "bytes=4-7" } });
  assert.equal(head.status, 206); assert.equal((await head.arrayBuffer()).byteLength, 4);
  // 从中间起播也能解出画面
  execFileSync("ffmpeg", ["-v", "error", "-ss", "31", "-i", url, "-frames:v", "1", "-f", "null", "-"]);
}
assert.equal((await fetch(B + it.old.play_path.replace(/-[0-9a-f]+\.mp4$/, "-0000000000.mp4"))).status, 404, "指纹不对的地址不给");
console.log("✓ prep：备成单个 MP4、列表里带地址、关键帧 2 秒一个、没备好时照旧 HLS");
done(0);
