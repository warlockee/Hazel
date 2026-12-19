// 装好的 Hazel 服务器自检：像一台新设备那样走一遍——设置页取连接码 → 登录 → 片库 → 封面 → 直接播 → 转码 → 远程访问状态。
// 三个系统的安装测试都跑它，用包里自带的 node 和 ffmpeg：
//   node selftest.mjs http://127.0.0.1:17680 <影片文件夹> <ffmpeg 路径>
// 会往影片文件夹里放两段测试片（Test/hazel-selftest-*），结束后删掉。
// 只对刚装好、还没有设备连过的服务器用：它会用掉「第一个管理员」的连接码（设置页随之关闭）。
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const [base, media, ffmpeg = "ffmpeg"] = process.argv.slice(2);
if (!base || !media) { console.error("用法：node selftest.mjs <服务器地址> <影片文件夹> [ffmpeg 路径]"); process.exit(2); }
const dir = path.join(media, "Test");
const files = [path.join(dir, "hazel-selftest-a.mp4"), path.join(dir, "hazel-selftest-b.avi")];
// Windows 上服务器还在转码的那个文件删不掉（被占着）：删不掉就留着，不算自检失败——测试用的影片文件夹由调用的人收拾
const cleanup = () => { for (const f of files) try { fs.rmSync(f, { force: true }); } catch {} try { fs.rmdirSync(dir); } catch {} };
let mark = Date.now();
const ok = (s) => { console.log(`  ✓ ${s}  [${((Date.now() - mark) / 1000).toFixed(1)}s]`); mark = Date.now(); };
const die = (s) => { console.error("  ✗ " + s); cleanup(); process.exit(1); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const until = async (secs, fn) => { for (let i = 0; i < secs * 2; i++) { const v = await fn().catch(() => null); if (v) return v; await sleep(500); } return null; };

fs.mkdirSync(dir, { recursive: true });
const ff = (args) => { const r = spawnSync(ffmpeg, ["-v", "error", "-y", ...args], { encoding: "utf8" }); if (r.status !== 0) die("自带的 ffmpeg 跑不了：" + (r.stderr || r.error || "").toString().slice(0, 300)); };
ff(["-f", "lavfi", "-i", "testsrc2=d=30:s=1280x720:r=24", "-f", "lavfi", "-i", "sine=d=30", "-c:v", "libx264", "-preset", "ultrafast", "-g", "48", "-pix_fmt", "yuv420p", "-c:a", "aac", "-movflags", "+faststart", files[0]]);
ff(["-f", "lavfi", "-i", "testsrc2=d=30:s=640x360:r=24", "-f", "lavfi", "-i", "sine=d=30", "-c:v", "mpeg4", "-c:a", "mp2", files[1]]);
ok("自带的 ffmpeg 能编码（H.264 / AAC / MPEG-4）");

const edge = async (token, method, p, body) => (await fetch(base + "/api/edge/request", {
  method: "POST", headers: { "content-type": "application/json", ...(token ? { authorization: "Bearer " + token } : {}) },
  body: JSON.stringify({ method, path: p, ...(body ? { body: Buffer.from(JSON.stringify(body)).toString("base64") } : {}) }),
})).json();

if (!(await until(30, async () => (await fetch(base + "/health")).status === 200))) die("服务器没有应答（/health）");
const html = (await (await fetch(base + "/setup", { headers: { accept: "text/html" } })).text()).replace(/&amp;/g, "&");
const code = (/[#&]c=([A-Z0-9]{12})(?![A-Z0-9])/.exec(html) || [])[1];
if (!code || !html.includes("<svg")) die("设置页上没有连接码 / 二维码（这台服务器已经有设备连过了？）");
ok("设置页给出了第一台设备的连接码和二维码");
const token = (await edge("", "POST", "/api/account/loginByPassword", { password: code }))?.data?.token;
if (!token) die("用连接码登录失败");
ok("新设备用连接码登录");

const list = async () => (await edge(token, "GET", "/api/videos?page=1&size=100"))?.data?.items || [];
const item = (items, n) => items.find((v) => v.title === "hazel-selftest-" + n);
const a = await until(90, async () => { await fetch(`${base}/k/${token}/library/refresh`); return item(await list(), "a")?.play_path && item(await list(), "b") && item(await list(), "a"); });
if (!a) die("片库里没出现测试片（扫库 / ffprobe 有问题）");
ok("扫库并识别出影片（ffprobe）");

const jpg = await until(60, async () => { const r = await fetch(`${base}/k/${token}/media/cover/${a.id}.jpg`); const b = Buffer.from(await r.arrayBuffer()); return r.status === 200 && b[0] === 0xff && b[1] === 0xd8 && b.length > 2000 && b; });
if (!jpg) die("封面没做出来");
ok(`封面（${Math.round(jpg.length / 1024)} KB）`);

const r1 = await fetch(`${base}/k/${token}${a.play_path}`, { headers: { range: "bytes=0-65535" } });
const b1 = Buffer.from(await r1.arrayBuffer());
if (r1.status !== 206 || b1.length !== 65536) die(`直接播放取不到数据（${r1.status}，${b1.length} 字节）`);
ok("直接播放（按范围取文件）");

// 要转码的片子：先是现场转码（HLS）；后台备片做完后改给备好的 MP4。哪一种都要用到 libx264
const b = item(await list(), "b");
const got = await until(120, async () => {
  const url = (await edge(token, "GET", `/api/videos/${b.id}/play?ep=1&page_texts=0&raw=1`))?.data?.video_url;
  if (!url) return null;
  if (!url.includes(".m3u8")) {
    const r = await fetch(url, { headers: { range: "bytes=0-65535" } }); const d = Buffer.from(await r.arrayBuffer());
    return r.status === 206 && d.subarray(4, 8).toString() === "ftyp" && "备好的 MP4";
  }
  const pl = await (await fetch(url)).text();
  const seg = pl.split("\n").find((l) => l && !l.startsWith("#"));
  if (!seg) return null;
  const r = await fetch(new URL(seg, url)); const d = Buffer.from(await r.arrayBuffer());
  return r.status === 200 && d.length > 5000 && `现场转码 HLS，第一段 ${Math.round(d.length / 1024)} KB`;
});
if (!got) die("要转码的片子播不出来");
ok(`转码播放（${got}）`);

const net = await until(30, async () => { const n = (await (await fetch(`${base}/api/net`, { headers: { authorization: "Bearer " + token } })).json())?.data; return n?.enabled && n.online && n; })
  || (await (await fetch(`${base}/api/net`, { headers: { authorization: "Bearer " + token } })).json())?.data;
if (!net?.enabled) die("远程访问组件没有跑起来");
ok(`远程访问：${net.online ? "已连上牵线服务" : "没连上牵线服务（这台机器能上网吗？）"}，网络类型 ${net.nat || "?"}，路由器入口 ${net.mapped ? "已开" : "没开（靠打洞）"}`);
cleanup();
console.log("SELFTEST_OK");
