// 重排 MP4：有的 MP4 声音和画面在文件里离得很远（隔着几十 MB，甚至先放完所有画面再放声音）。自带 mpv 的 App 会另开一路读声音，
// 浏览器不会：它来回跳着读，每跳一次就断开重来一次——跨洋的路上跳一次白等一趟、在路上的全作废，放 125 MB 的片段能下掉 800 MB。
// 这里不复制影片、不转码：读出索引，按时间把画面和声音每半秒一段交错排好，对外拼出一个等价的 MP4
//   [ftyp][索引，偏移全部换成新位置的][mdat：半秒画面、半秒声音、半秒画面……]
// 数据照新的先后从原文件里现取，磁盘上不存任何东西。挨得近的（绝大多数 MP4）不管，返回 null。
import fsp from "node:fs/promises";
import { MAX_MOOV, boxes, child, editShift, parseTrak, topBoxes, u32 } from "./vmkv.mjs";

const SLICE = 0.5;               // 一段多少秒
const FAR = 3 << 20;             // 同一时刻的画面和声音在文件里隔着这么远，才值得重排（浏览器往前多读两三 MB 不会断开重来）
const KEEP = 6;

const box = (type, ...parts) => { const n = parts.reduce((a, p) => a + p.length, 8), h = Buffer.alloc(8); h.writeUInt32BE(n, 0); h.write(type, 4, "latin1"); return Buffer.concat([h, ...parts], n); };
const full = (rows, w) => { const b = Buffer.alloc(8 + rows.length * w); b.writeUInt32BE(rows.length, 4); return b; };
const secs = (t, i) => t.dts[i] / t.timescale;

/** 同一时刻，画面和声音在文件里最远隔多少字节 */
function apart(v, a) {
  let far = 0;
  for (let i = 0, j = 0; i < v.n; i++) {
    if (i && secs(v, i) - secs(v, i - 1) < 0) return 0;
    while (j + 1 < a.n && secs(a, j + 1) <= secs(v, i)) j++;
    if (i % 24 === 0) far = Math.max(far, Math.abs(v.off[i] - a.off[j]));
  }
  return far;
}

/** slice / far 给测试用：slice 很大 = 先放完一条轨道再放下一条（造一部「离得远」的片子） */
export async function weave(file, { slice = SLICE, far = FAR } = {}) {
  const fd = await fsp.open(file, "r");
  let buf, ftyp, fileSize;
  try {
    fileSize = (await fd.stat()).size;
    const top = await topBoxes(fd, fileSize), m = top.find((b) => b.type === "moov"), f = top.find((b) => b.type === "ftyp");
    if (!m || m.len > MAX_MOOV || top.some((b) => b.type === "moof")) return null;
    buf = Buffer.alloc(m.len); await fd.read(buf, 0, m.len, m.off);
    ftyp = Buffer.alloc(f && f.len < 4096 ? f.len : 0); if (ftyp.length) await fd.read(ftyp, 0, ftyp.length, f.off);
  } finally { await fd.close(); }
  const moov = boxes(buf, 0, buf.length).next().value, mvhd = child(buf, moov, "mvhd");
  if (!mvhd || child(buf, moov, "mvex") || child(buf, moov, "cmov")) return null;
  const all = [];
  for (const b of boxes(buf, moov.body, moov.end)) if (b.type === "trak") { const t = parseTrak(buf, b); if (t?.n && (t.kind === "vide" || t.kind === "soun")) all.push(t); }
  const video = all.find((t) => t.kind === "vide"), audio = all.find((t) => t.kind === "soun");
  if (!video || !audio || apart(video, audio) < far) return null;
  const tracks = [video, ...all.filter((t) => t !== video)];
  for (const t of tracks) {
    for (const b of boxes(buf, t.stbl.body, t.stbl.end)) if (b.type === "saio" || b.type === "saiz") return null;   // 加密的：另有一份偏移表
    for (let i = 0; i < t.n; i++) if (t.off[i] + t.size[i] > fileSize) return null;
    t.at = 0; t.chunks = [];
  }
  // 一段一段排：每段里先画面后声音。连着的字节并成一截，读的时候一次读
  const vAt = [], src = [], len = [];
  let pos = 0;
  for (let k = 1; tracks.some((t) => t.at < t.n); k++) for (const t of tracks) {
    const from = t.at; while (t.at < t.n && secs(t, t.at) < k * slice) t.at++;
    if (t.at === from) continue;
    t.chunks.push([pos, t.at - from]);
    for (let i = from; i < t.at; i++) {
      const l = len.length - 1;
      if (l >= 0 && i > from && src[l] + len[l] === t.off[i]) len[l] += t.size[i]; else { vAt.push(pos); src.push(t.off[i]); len.push(t.size[i]); }
      pos += t.size[i];
    }
  }
  // 新的索引：每条轨道只换「块在哪、每块几个采样」两张表，别的原样。没带上的轨道（时间码、章节）整条去掉，指向它们的引用也去掉。
  // 块的位置要算上索引自己的长度：先当它是 0 排一遍，量出长度（表的大小不随数值变），再排真的
  let base = 0;
  const same = (c) => buf.subarray(c.off, c.end);
  const copy = (b, swap) => box(b.type, ...[...boxes(buf, b.body, b.end)].map(swap).filter(Boolean));
  const stsc = (t) => { const rows = []; t.chunks.forEach(([, n], i) => { if (rows.at(-1)?.[1] !== n) rows.push([i + 1, n]); }); const b = full(rows, 12); rows.forEach(([c, n], i) => { b.writeUInt32BE(c, 8 + i * 12); b.writeUInt32BE(n, 12 + i * 12); b.writeUInt32BE(1, 16 + i * 12); }); return box("stsc", b); };
  const co64 = (t) => { const b = full(t.chunks, 8); t.chunks.forEach(([at], i) => b.writeBigUInt64BE(BigInt(base + at), 8 + i * 8)); return box("co64", b); };
  const stbl = (t) => copy(t.stbl, (c) => (c.type === "stsc" ? stsc(t) : c.type === "stco" || c.type === "co64" ? co64(t) : same(c)));
  const into = (b, path, leaf) => copy(b, (c) => (c.type === "tref" ? null : c.type !== path[0] ? same(c) : path.length > 1 ? into(c, path.slice(1), leaf) : leaf()));
  const index = () => copy(moov, (c) => { if (c.type !== "trak") return same(c); const t = tracks.find((x) => x.trak.off === c.off); return t ? into(c, ["mdia", "minf", "stbl"], () => stbl(t)) : null; });
  const mdat = Buffer.alloc(16); mdat.writeUInt32BE(1, 0); mdat.write("mdat", 4, "latin1"); mdat.writeBigUInt64BE(BigInt(16 + pos), 8);
  base = ftyp.length + index().length + 16;
  const head = Buffer.concat([ftyp, index(), mdat]);
  if (head.length !== base) throw new Error("开头的长度算错了");
  const keys = [];
  const shift = editShift(buf, video, u32(buf, mvhd.body + (buf[mvhd.body] === 1 ? 20 : 12)));
  if (shift !== null) for (let i = 0; i < video.n; i++) if (video.sync[i]) keys.push(Math.max(0, (video.dts[i] + video.cto[i] + shift) / video.timescale));
  return { file, head, size: base + pos, vAt: Float64Array.from(vAt, (x) => x + base), src: Float64Array.from(src), len: Float64Array.from(len), keys };
}

const plans = new Map(), kept = new Set();   // key -> plan | null；方案只在内存里留最近几部
/** 该重排的返回方案，不用重排、做不了的返回 null。key 要随文件大小和修改时间变 */
export function weavePlan(file, key) {
  if (plans.has(key)) { if (kept.delete(key)) kept.add(key); return plans.get(key); }
  const job = weave(file).catch(() => null); plans.set(key, job);
  job.then((p) => { if (!p) return; kept.delete(key); kept.add(key); for (const k of kept) { if (kept.size <= KEEP) break; kept.delete(k); plans.delete(k); } });   // 不用重排的只占一个 null，不清
  return job;
}

/** 按 Range 把重排过的发出去 */
export function sendWeave(req, res, plan, extra = {}) {
  const range = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range || "");
  let start = 0, end = plan.size - 1, code = 200;
  if (range) {
    if (range[1]) start = +range[1];
    if (range[2]) end = Math.min(+range[2], end);
    if (!range[1] && range[2]) { start = Math.max(0, plan.size - +range[2]); end = plan.size - 1; }
    if (start > end || start >= plan.size) { res.writeHead(416, { "Content-Range": `bytes */${plan.size}`, "Content-Length": 0 }).end(); return; }
    code = 206;
  }
  res.writeHead(code, { "Content-Type": "video/mp4", "Content-Length": end - start + 1, "Accept-Ranges": "bytes", ...extra, ...(code === 206 && { "Content-Range": `bytes ${start}-${end}/${plan.size}` }) });
  if (req.method === "HEAD") return res.end();
  let closed = false; res.on("close", () => { closed = true; });
  const write = (b) => new Promise((ok) => { if (closed || res.write(b)) return ok(); const done = () => { res.off("drain", done); res.off("close", done); ok(); }; res.on("drain", done); res.on("close", done); });
  (async () => {
    let fd = null, pos = start;
    try {
      if (pos < plan.head.length) { const b = plan.head.subarray(pos, end + 1); await write(b); pos += b.length; }
      let k = 0;
      for (let a = 0, b = plan.src.length - 1; a <= b;) { const m = (a + b) >> 1; if (plan.vAt[m] <= pos) { k = m; a = m + 1; } else b = m - 1; }
      // 头一截只读 64KB：第一个字节早点出去；之后 1MB 一截，一截里的几小段同时读
      for (let cap = 64 << 10; pos <= end && !closed; cap = 1 << 20) {
        const want = Math.min(cap, end + 1 - pos), out = Buffer.allocUnsafe(want), reads = [];
        for (let o = 0; o < want;) {
          const skip = pos + o - plan.vAt[k], n = Math.min(want - o, plan.len[k] - skip);
          reads.push([o, n, plan.src[k] + skip]); o += n; if (skip + n >= plan.len[k]) k++;
        }
        fd ??= await fsp.open(plan.file, "r");
        await Promise.all(reads.map(async ([o, n, at]) => { for (let got = 0; got < n;) { const { bytesRead } = await fd.read(out, o + got, n - got, at + got); if (!bytesRead) throw new Error("原文件读不到这么多"); got += bytesRead; } }));
        await write(out); pos += want;
      }
      res.end();
    } catch { res.destroy(); }
    finally { await fd?.close().catch(() => {}); }
  })();
}
