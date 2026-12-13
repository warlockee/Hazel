// 「分片索引」的虚拟文件：普通 MP4 / MOV 的索引（moov）是一整块，两小时的片有 1.5～10MB，播放器要把它全部下完才能出第一帧。
// 这里不复制影片：读出原文件的索引后，对外拼出一个等价的分片 MP4（fragmented MP4）——
//   [ftyp][moov：只有轨道信息，几 KB][sidx：每条轨道一份总目录，每个分片 12 字节] 然后每个分片 [moof：这 2 秒的索引][mdat 头][原文件里的一段连续字节]
// 起播只要下「开头 + 第一个分片」（几十 KB + 第一个关键帧），和片长无关；跳转时播放器查 sidx 直接取那个分片。
// 影片数据原样从原文件按偏移读，moof 是现算的，磁盘上不存任何东西。
import fsp from "node:fs/promises";

const MAX_MOOV = 256 * 1024 * 1024;
const MIN_FRAG_SEC = 2;
const u32 = (b, o) => b.readUInt32BE(o);

function* boxes(buf, start, end) {
  for (let off = start; off + 8 <= end;) {
    let len = u32(buf, off), hdr = 8;
    const type = buf.toString("latin1", off + 4, off + 8);
    if (len === 1) { len = Number(buf.readBigUInt64BE(off + 8)); hdr = 16; }
    else if (len === 0) len = end - off;
    if (len < hdr || off + len > end) throw new Error("盒子越界");
    yield { type, off, len, body: off + hdr, end: off + len };
    off += len;
  }
}
const child = (buf, b, type) => { for (const c of boxes(buf, b.body, b.end)) if (c.type === type) return c; return null; };
const raw = (buf, b) => buf.subarray(b.off, b.end);
const be32 = (...v) => { const b = Buffer.alloc(4 * v.length); v.forEach((x, i) => b.writeUInt32BE(x >>> 0, i * 4)); return b; };
const be64 = (v) => { const b = Buffer.alloc(8); b.writeBigUInt64BE(BigInt(Math.max(0, Math.round(v)))); return b; };
const box = (type, ...parts) => { const body = Buffer.concat(parts); const h = Buffer.alloc(8); h.writeUInt32BE(body.length + 8, 0); h.write(type, 4, "latin1"); return Buffer.concat([h, body]); };
const full = (type, ver, flags, ...parts) => box(type, be32(((ver << 24) | flags) >>> 0), ...parts);

async function topBoxes(fd, size) {
  const out = [], b = Buffer.alloc(16);
  for (let off = 0; off + 8 <= size && out.length < 64;) {
    await fd.read(b, 0, 16, off);
    let len = b.readUInt32BE(0);
    const type = b.toString("latin1", 4, 8);
    if (len === 1) len = Number(b.readBigUInt64BE(8));
    else if (len === 0) len = size - off;
    if (len < 8 || off + len > size) return null;
    out.push({ type, off, len });
    off += len;
  }
  return out;
}

/** 一条轨道的采样表展开成数组：每个采样的文件偏移、大小、解码时间、时长、显示时间差、是不是关键帧 */
function parseTrak(buf, trak) {
  const tkhd = child(buf, trak, "tkhd"), mdia = child(buf, trak, "mdia");
  const mdhd = mdia && child(buf, mdia, "mdhd"), hdlr = mdia && child(buf, mdia, "hdlr"), minf = mdia && child(buf, mdia, "minf");
  const stbl = minf && child(buf, minf, "stbl");
  if (!tkhd || !mdhd || !hdlr || !stbl) return null;
  const kind = buf.toString("latin1", hdlr.body + 8, hdlr.body + 12);
  const id = u32(buf, tkhd.body + (buf[tkhd.body] === 1 ? 20 : 12));
  const timescale = u32(buf, mdhd.body + (buf[mdhd.body] === 1 ? 20 : 12));
  const t = (name) => child(buf, stbl, name);
  const stsd = t("stsd"), stts = t("stts"), ctts = t("ctts"), stss = t("stss"), stsc = t("stsc"), stsz = t("stsz"), stco = t("stco"), co64 = t("co64");
  if (!stsd || !stts || !stsc || !stsz || !(stco || co64) || !timescale) return null;
  if (u32(buf, stsd.body + 4) !== 1) throw new Error("一条轨道有多种编码参数");
  const n = u32(buf, stsz.body + 8), fixed = u32(buf, stsz.body + 4);
  const tr = { id, kind, timescale, n, trak, tkhd, mdia, mdhd, hdlr, minf, stbl, stsd, edts: child(buf, trak, "edts") };
  if (!n) return tr;
  if (n > 4_000_000) throw new Error("采样太多");
  const size = new Uint32Array(n), off = new Float64Array(n), dts = new Float64Array(n + 1), dur = new Uint32Array(n), cto = new Int32Array(n), sync = new Uint8Array(n);
  for (let i = 0; i < n; i++) size[i] = fixed || u32(buf, stsz.body + 12 + i * 4);
  // 采样 → 块 → 偏移
  const nChunk = u32(buf, (stco || co64).body + 4), nStsc = u32(buf, stsc.body + 4);
  const chunkOff = (c) => stco ? u32(buf, stco.body + 8 + c * 4) : Number(buf.readBigUInt64BE(co64.body + 8 + c * 8));
  let s = 0;
  for (let e = 0; e < nStsc && s < n; e++) {
    const p = stsc.body + 8 + e * 12;
    const first = u32(buf, p) - 1, per = u32(buf, p + 4), last = e + 1 < nStsc ? u32(buf, p + 12) - 1 : nChunk;
    if (u32(buf, p + 8) !== 1) throw new Error("一条轨道有多种编码参数");
    for (let c = first; c < last && s < n; c++) {
      let o = chunkOff(c);
      for (let k = 0; k < per && s < n; k++, s++) { off[s] = o; o += size[s]; }
    }
  }
  if (s !== n) throw new Error("块表和采样数对不上");
  // 时间
  let i = 0, d = 0;
  for (let e = 0, m = u32(buf, stts.body + 4); e < m; e++) {
    const cnt = u32(buf, stts.body + 8 + e * 8), delta = u32(buf, stts.body + 12 + e * 8);
    for (let k = 0; k < cnt && i < n; k++, i++) { dts[i] = d; dur[i] = delta; d += delta; }
  }
  if (i !== n) throw new Error("时间表和采样数对不上");
  dts[n] = d;
  if (ctts) {
    let j = 0;
    for (let e = 0, m = u32(buf, ctts.body + 4); e < m; e++) {
      const cnt = u32(buf, ctts.body + 8 + e * 8), v = buf.readInt32BE(ctts.body + 12 + e * 8);
      for (let k = 0; k < cnt && j < n; k++, j++) cto[j] = v;
    }
  }
  if (stss) for (let e = 0, m = u32(buf, stss.body + 4); e < m; e++) { const k = u32(buf, stss.body + 8 + e * 4) - 1; if (k < n) sync[k] = 1; }
  else sync.fill(1);
  return Object.assign(tr, { size, off, dts, dur, cto, sync });
}

/** 读文件、排出分片。做不了（不是普通 MP4、已经是分片的、音画没有交错存放…）返回 null */
async function build(file) {
  const fd = await fsp.open(file, "r");
  let buf, fileSize;
  try {
    fileSize = (await fd.stat()).size;
    const top = await topBoxes(fd, fileSize);
    const moovBox = top?.find((b) => b.type === "moov");
    if (!moovBox || moovBox.len > MAX_MOOV || top.some((b) => b.type === "moof")) return null;
    buf = Buffer.alloc(moovBox.len);
    await fd.read(buf, 0, moovBox.len, moovBox.off);
  } finally { await fd.close(); }
  const moov = boxes(buf, 0, buf.length).next().value;
  if (child(buf, moov, "mvex") || child(buf, moov, "cmov")) return null;
  const mvhd = child(buf, moov, "mvhd");
  if (!mvhd) return null;
  const all = [];
  for (const b of boxes(buf, moov.body, moov.end)) if (b.type === "trak") { const t = parseTrak(buf, b); if (t && t.n) all.push(t); }
  const video = all.find((t) => t.kind === "vide");
  if (!video) return null;
  const tracks = [video, ...all.filter((t) => t.kind === "soun")];
  for (const t of tracks) for (let i = 0; i < t.n; i += 997) if (t.off[i] + t.size[i] > fileSize) throw new Error("采样在文件之外");

  // 分片：从关键帧切，每片至少 minSec 秒；sidx 的条目数只有 16 位，太多就加长
  let starts, minSec = MIN_FRAG_SEC;
  for (;; minSec *= 2) {
    starts = [0];
    for (let i = 1, base = 0; i < video.n; i++) if (video.sync[i] && video.dts[i] - video.dts[base] >= minSec * video.timescale) { starts.push(i); base = i; }
    if (starts.length <= 60000) break;
  }
  const nf = starts.length;
  // 每条轨道在每个分片里的采样范围 [from[k], from[k+1])
  for (const t of tracks) {
    t.from = new Uint32Array(nf + 1); t.from[nf] = t.n;
    if (t === video) { t.from.set(starts); continue; }
    let p = 0;
    for (let k = 1; k < nf; k++) {
      const lim = video.dts[starts[k]] / video.timescale * t.timescale;
      while (p < t.n && t.dts[p] < lim) p++;
      t.from[k] = p;
    }
  }
  const lo = new Float64Array(nf), dataLen = new Float64Array(nf), moofLen = new Uint32Array(nf), vOff = new Float64Array(nf + 1);
  let payload = 0, sent = 0;
  for (let k = 0; k < nf; k++) {
    let a = Infinity, b = 0, m = 8 + 16;
    for (const t of tracks) {
      const s = t.from[k], e = t.from[k + 1];
      if (s === e) continue;
      let runs = 1;
      for (let i = s; i < e; i++) {
        if (i > s && t.off[i] !== t.off[i - 1] + t.size[i - 1]) runs++;
        if (t.off[i] < a) a = t.off[i];
        if (t.off[i] + t.size[i] > b) b = t.off[i] + t.size[i];
        payload += t.size[i];
      }
      m += 8 + (t === video ? 16 : 20) + 20 + runs * 20 + (e - s) * (t === video ? 16 : 8);
    }
    if (a === Infinity) { a = 0; b = 0; }
    lo[k] = a; dataLen[k] = b - a; moofLen[k] = m; sent += b - a;
    if (b - a > 0x7ff00000) return null;
  }
  // 音画没有交错存放（比如先放完所有画面再放声音）：每片要带上一大段无关数据，不划算
  if (sent > payload * 1.25 + 1e6) return null;

  // 开头：ftyp + 只有轨道信息的 moov + sidx
  const v1 = buf[mvhd.body] === 1;
  const movieDur = v1 ? Number(buf.readBigUInt64BE(mvhd.body + 24)) : u32(buf, mvhd.body + 16);
  const emptyStbl = (t) => box("stbl", raw(buf, t.stsd), full("stts", 0, 0, be32(0)), full("stsc", 0, 0, be32(0)), full("stsz", 0, 0, be32(0, 0)), full("stco", 0, 0, be32(0)));
  const traks = tracks.map((t) => box("trak", raw(buf, t.tkhd), ...(t.edts ? [raw(buf, t.edts)] : []),
    box("mdia", raw(buf, t.mdhd), raw(buf, t.hdlr),
      box("minf", ...[...boxes(buf, t.minf.body, t.minf.end)].filter((b) => b.type !== "stbl").map((b) => raw(buf, b)), emptyStbl(t)))));
  const mvex = box("mvex", full("mehd", 1, 0, be64(movieDur)), ...tracks.map((t) => full("trex", 0, 0, be32(t.id, 1, 0, 0, 0))));
  const init = Buffer.concat([box("ftyp", Buffer.from("iso5"), be32(512), Buffer.from("iso5iso6mp41")), box("moov", raw(buf, mvhd), ...traks, mvex)]);
  // 每条轨道一份 sidx（只给画面轨道的话，播放器给声音定位时找不到条目，会从头一个个分片读过去）
  const sidxOf = (t, after) => {
    const refs = Buffer.alloc(nf * 12);
    for (let k = 0; k < nf; k++) {
      refs.writeUInt32BE(moofLen[k] + 8 + dataLen[k], k * 12);
      refs.writeUInt32BE(t.dts[t.from[k + 1]] - t.dts[t.from[k]], k * 12 + 4);
      refs.writeUInt32BE(0x90000000, k * 12 + 8);   // 从关键帧开始
    }
    const cnt = Buffer.alloc(4); cnt.writeUInt16BE(nf, 2);
    return full("sidx", 1, 0, be32(t.id, t.timescale), be64(t.dts[0] + (t === video ? t.cto[0] : 0)), be64(after), cnt, refs);
  };
  const sidxLen = 12 + 8 + 16 + 4 + nf * 12;
  const sidx = Buffer.concat(tracks.map((t, i) => sidxOf(t, (tracks.length - 1 - i) * sidxLen)));
  const head = Buffer.concat([init, sidx]);
  vOff[0] = head.length;
  for (let k = 0; k < nf; k++) vOff[k + 1] = vOff[k] + moofLen[k] + 8 + dataLen[k];
  for (const t of tracks) { delete t.trak; delete t.tkhd; delete t.mdia; delete t.mdhd; delete t.hdlr; delete t.minf; delete t.stbl; delete t.stsd; delete t.edts; }

  /** 第 k 个分片的 moof + mdat 头 */
  const fragHead = (k) => {
    const out = Buffer.alloc(moofLen[k] + 8);
    let p = 0;
    const w = (v) => { out.writeUInt32BE(v >>> 0, p); p += 4; };
    const tag = (s) => { out.write(s, p, "latin1"); p += 4; };
    w(moofLen[k]); tag("moof");
    w(16); tag("mfhd"); w(0); w(k + 1);
    for (const t of tracks) {
      const s = t.from[k], e = t.from[k + 1];
      if (s === e) continue;
      const isV = t === video, trafAt = p;
      w(0); tag("traf");
      if (isV) { w(16); tag("tfhd"); w(0x020000); w(t.id); }
      else { w(20); tag("tfhd"); w(0x020020); w(t.id); w(0x02000000); }
      w(20); tag("tfdt"); w(0x01000000); out.writeBigUInt64BE(BigInt(t.dts[s]), p); p += 8;
      for (let i = s; i < e;) {
        let j = i + 1;
        while (j < e && t.off[j] === t.off[j - 1] + t.size[j - 1]) j++;
        w(20 + (j - i) * (isV ? 16 : 8)); tag("trun"); w(0x01000000 | (isV ? 0xf01 : 0x301)); w(j - i);
        w(moofLen[k] + 8 + (t.off[i] - lo[k]));
        for (let x = i; x < j; x++) {
          w(t.dur[x]); w(t.size[x]);
          if (isV) { w(t.sync[x] ? 0x02000000 : 0x01010000); out.writeInt32BE(t.cto[x], p); p += 4; }
        }
        i = j;
      }
      out.writeUInt32BE(p - trafAt, trafAt);
    }
    w(8 + dataLen[k]); tag("mdat");
    return out;
  };
  return { file, size: vOff[nf], head, nf, vOff, lo, dataLen, fragHead };
}

const plans = new Map();   // key -> plan | null；内存里留最近几部（一部两小时的片约十几 MB）
const KEEP = 6;
/** 返回 { size, … } 给 sendVfrag 用；做不了返回 null。key 要随文件大小和修改时间变 */
export async function vfragPlan(file, key) {
  if (plans.has(key)) { const p = plans.get(key); plans.delete(key); plans.set(key, p); return p; }
  let plan = null;
  try { plan = await build(file); } catch { plan = null; }
  plans.set(key, plan);
  let live = [...plans].filter(([, p]) => p).length;
  for (const [k, p] of plans) { if (live <= KEEP) break; if (p && k !== key) { plans.delete(k); live--; } }
  return plan;
}

/** 按 Range 把虚拟文件发出去 */
export function sendVfrag(req, res, plan, ctype, extra = {}) {
  const range = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range || "");
  let start = 0, end = plan.size - 1, code = 200;
  if (range) {
    if (range[1]) start = +range[1];
    if (range[2]) end = Math.min(+range[2], end);
    if (!range[1] && range[2]) { start = plan.size - +range[2]; end = plan.size - 1; }
    if (start > end || start >= plan.size) { res.writeHead(416, { "Content-Range": `bytes */${plan.size}` }).end(); return; }
    code = 206;
  }
  res.writeHead(code, {
    "Content-Type": ctype, "Content-Length": end - start + 1, "Accept-Ranges": "bytes", ...extra,
    ...(code === 206 && { "Content-Range": `bytes ${start}-${end}/${plan.size}` }),
  });
  if (req.method === "HEAD") return res.end();
  let closed = false;
  res.on("close", () => { closed = true; });
  const write = (b) => new Promise((ok) => { if (closed) return ok(); if (res.write(b)) ok(); else { const done = () => { res.off("drain", done); res.off("close", done); ok(); }; res.on("drain", done); res.on("close", done); } });
  (async () => {
    let fd = null, pos = start;
    try {
      if (pos < plan.head.length) { const b = plan.head.subarray(pos, Math.min(plan.head.length, end + 1)); await write(b); pos += b.length; }
      // 二分找 pos 落在哪个分片
      let k = 0;
      for (let a = 0, b = plan.nf - 1; a <= b;) { const m = (a + b) >> 1; if (plan.vOff[m] <= pos) { k = m; a = m + 1; } else b = m - 1; }
      const chunk = Buffer.alloc(1 << 20);
      for (; pos <= end && !closed && k < plan.nf; k++) {
        const fh = plan.fragHead(k), dataAt = plan.vOff[k] + fh.length;
        if (pos < dataAt) { const b = fh.subarray(pos - plan.vOff[k], Math.min(fh.length, end + 1 - plan.vOff[k])); await write(b); pos += b.length; }
        const stop = Math.min(end + 1, plan.vOff[k + 1]);
        while (pos < stop && !closed) {
          fd ??= await fsp.open(plan.file, "r");
          const { bytesRead } = await fd.read(chunk, 0, Math.min(chunk.length, stop - pos), plan.lo[k] + (pos - dataAt));
          if (!bytesRead) throw new Error("原文件读不到这么多");
          await write(Buffer.from(chunk.subarray(0, bytesRead)));
          pos += bytesRead;
        }
      }
      res.end();
    } catch { res.destroy(); }
    finally { await fd?.close().catch(() => {}); }
  })();
}
