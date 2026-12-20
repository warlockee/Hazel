// 「索引挪到开头」：MP4 / MOV 的索引（moov）如果在文件末尾，播放器起播要先取开头、再跳到末尾取索引、再跳回来（多两次请求）。
// 这里不复制影片：只把改好偏移的 moov 存进缓存（每部几 MB），对外拼出一个「虚拟文件」——
//   [mdat 之前的盒子] + [改过的 moov] + [mdat … 原 moov 之前] + [原 moov 之后]
// 总大小和原文件一样，播放器一次请求就能拿到索引开播。影片数据仍然从原文件按偏移读。
import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import crypto from "node:crypto";

const MAX_MOOV = 256 * 1024 * 1024;
const CONTAINERS = new Set(["trak", "mdia", "minf", "stbl"]);

async function topBoxes(fd, size) {
  const out = [], b = Buffer.alloc(16);
  for (let off = 0; off + 8 <= size && out.length < 64;) {
    await fd.read(b, 0, 16, off);
    let len = b.readUInt32BE(0);
    const type = b.toString("latin1", 4, 8);
    if (len === 1) len = Number(b.readBigUInt64BE(8));
    else if (len === 0) len = size - off;
    if (len < 8 || off + len > size) return null;   // 坏文件 / 没写完
    out.push({ type, off, len });
    off += len;
  }
  return out;
}

/** 把 moov 里所有 stco / co64 的块偏移加上 shift；32 位装不下就返回 false */
function shiftOffsets(buf, start, end, shift) {
  for (let off = start; off + 8 <= end;) {
    let len = buf.readUInt32BE(off), hdr = 8;
    const type = buf.toString("latin1", off + 4, off + 8);
    if (len === 1) { len = Number(buf.readBigUInt64BE(off + 8)); hdr = 16; }
    else if (len === 0) len = end - off;
    if (len < 8 || off + len > end) return false;
    if (CONTAINERS.has(type)) { if (!shiftOffsets(buf, off + hdr, off + len, shift)) return false; }
    else if (type === "stco" || type === "co64") {
      const n = buf.readUInt32BE(off + hdr + 4), p = off + hdr + 8, w = type === "stco" ? 4 : 8;
      if (p + n * w > off + len) return false;
      for (let i = 0; i < n; i++) {
        if (w === 4) { const v = buf.readUInt32BE(p + i * 4) + shift; if (v > 0xffffffff) return false; buf.writeUInt32BE(v, p + i * 4); }
        else buf.writeBigUInt64BE(buf.readBigUInt64BE(p + i * 8) + BigInt(shift), p + i * 8);
      }
    }
    off += len;
  }
  return true;
}

const plans = new Map();   // key -> plan | null（内存里记一份，免得每次请求都读盘）

/** 返回 { size, parts: [{ file, start, len }] }；不需要 / 做不了返回 null。key 要随文件大小和修改时间变（换了文件就重做）。 */
export async function faststartPlan(file, key, cacheDir) {
  if (plans.has(key)) return plans.get(key);
  const h = crypto.createHash("sha1").update(key).digest("hex");
  const meta = path.join(cacheDir, `${h}.json`), moovFile = path.join(cacheDir, `${h}.moov`);
  let plan = null;
  try {
    const j = JSON.parse(await fsp.readFile(meta, "utf8"));
    plan = j.parts ? { size: j.size, parts: j.parts.map((p) => ({ ...p, file: p.moov ? moovFile : file })) } : null;
    if (plan && !fs.existsSync(moovFile)) throw new Error("moov 缓存丢了");
    plans.set(key, plan);
    return plan;
  } catch {}
  let parts = null, size = 0;
  const fd = await fsp.open(file, "r");
  try {
    size = (await fd.stat()).size;
    const boxes = await topBoxes(fd, size);
    const moov = boxes?.find((b) => b.type === "moov"), mdats = boxes?.filter((b) => b.type === "mdat") || [];
    // 只处理最常见的形状：所有 mdat 都在 moov 前面，没有分片（moof）
    if (moov && mdats.length && mdats.every((m) => m.off < moov.off) && moov.len <= MAX_MOOV && !boxes.some((b) => b.type === "moof")) {
      const buf = Buffer.alloc(moov.len);
      await fd.read(buf, 0, moov.len, moov.off);
      const hdr = buf.readUInt32BE(0) === 1 ? 16 : 8;
      if (shiftOffsets(buf, hdr, moov.len, moov.len)) {
        await fsp.mkdir(cacheDir, { recursive: true });
        await fsp.writeFile(`${moovFile}.tmp`, buf);
        await fsp.rename(`${moovFile}.tmp`, moovFile);
        const m0 = mdats[0].off, end = moov.off + moov.len;
        parts = [{ start: 0, len: m0 }, { moov: true, start: 0, len: moov.len }, { start: m0, len: moov.off - m0 }, { start: end, len: size - end }].filter((p) => p.len > 0);
      }
    }
  } finally { await fd.close(); }
  await fsp.mkdir(cacheDir, { recursive: true });
  await fsp.writeFile(meta, JSON.stringify(parts ? { size, parts } : { none: true }));
  plan = parts ? { size, parts: parts.map((p) => ({ ...p, file: p.moov ? moovFile : file })) } : null;
  plans.set(key, plan);
  return plan;
}

/** 按 Range 把虚拟文件的若干段依次发出去 */
export function sendParts(req, res, plan, ctype, extra = {}) {
  const range = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range || "");
  let start = 0, end = plan.size - 1, code = 200;
  if (range) {
    if (range[1]) start = +range[1];
    if (range[2]) end = Math.min(+range[2], end);
    if (!range[1] && range[2]) { start = plan.size - +range[2]; end = plan.size - 1; }
    if (start > end || start >= plan.size) { res.writeHead(416, { "Content-Range": `bytes */${plan.size}`, "Content-Length": 0 }).end(); return; }
    code = 206;
  }
  res.writeHead(code, {
    "Content-Type": ctype, "Content-Length": end - start + 1, "Accept-Ranges": "bytes", ...extra,
    ...(code === 206 && { "Content-Range": `bytes ${start}-${end}/${plan.size}` }),
  });
  if (req.method === "HEAD") return res.end();
  const todo = [];
  let pos = 0;
  for (const p of plan.parts) {
    const a = Math.max(start, pos), b = Math.min(end, pos + p.len - 1);
    if (a <= b) todo.push({ file: p.file, start: p.start + a - pos, end: p.start + b - pos });
    pos += p.len;
  }
  // 头一截只读 64KB：第一个字节早到（网络盘上读满 1MB 要十来毫秒）；后面 1MB 一截
  const FIRST = 64 << 10;
  if (todo.length && todo[0].end - todo[0].start >= 2 * FIRST) {
    const t = todo[0];
    todo.splice(0, 1, { file: t.file, start: t.start, end: t.start + FIRST - 1 }, { file: t.file, start: t.start + FIRST, end: t.end });
  }
  let cur = null, closed = false;
  res.on("close", () => { closed = true; cur?.destroy(); });
  const next = () => {
    if (closed) return;
    const t = todo.shift();
    if (!t) return res.end();
    cur = fs.createReadStream(t.file, { start: t.start, end: t.end, highWaterMark: Math.min(1 << 20, t.end - t.start + 1) });
    cur.on("error", () => res.destroy());
    cur.on("end", next);
    cur.pipe(res, { end: false });
  };
  next();
}
