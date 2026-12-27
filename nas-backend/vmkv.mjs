// 虚拟 MKV：普通 MP4 / MOV 的索引（moov）是一整块，两小时的片有 1.5～10MB，播放器要把它全部下完才能出第一帧。
// 这里不复制影片：读出原文件的索引后，对外拼出一个等价的 MKV——
//   [文件头 + 轨道信息，几百字节][Cues：每个关键帧一条 23 字节的目录] 然后每 2 秒左右一个 Cluster：[时间] + 每一帧 [9 字节的块头][原文件里这一帧的字节]
// 起播只要下「开头 + 第一个关键帧」，和片长无关；跳转时播放器查 Cues 直接取那个 Cluster，一次请求。
// 影片数据原样从原文件按偏移读，块头是现算的，磁盘上不存任何东西。
// （试过拼成分片 MP4：播放器的解封装库在「往回跳再接着播」时会跳过中间的内容、一个分片一个分片地读过去，MKV 没有这个毛病。）
import fsp from "node:fs/promises";
import os from "node:os";

export const MAX_MOOV = 256 * 1024 * 1024;
const MIN_CLUSTER_SEC = 2, MAX_CLUSTER_SEC = 30;
export const u32 = (b, o) => b.readUInt32BE(o);

export function* boxes(buf, start, end) {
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
export const child = (buf, b, type) => { for (const c of boxes(buf, b.body, b.end)) if (c.type === type) return c; return null; };

export async function topBoxes(fd, size) {
  const out = [], b = Buffer.alloc(16);
  for (let off = 0; off + 8 <= size && out.length < 64;) {
    await fd.read(b, 0, 16, off);
    let len = b.readUInt32BE(0);
    const type = b.toString("latin1", 4, 8);
    if (len === 1) len = Number(b.readBigUInt64BE(8));
    else if (len === 0) len = size - off;
    if (len < 8) break;                                   // 文件尾巴上的填充 / 垃圾：前面认出来的照用
    if (off + len > size) { if (type !== "mdat") break; len = size - off; }   // 没写完整的 mdat（下载中断过）：采样在不在文件里后面会查
    out.push({ type, off, len });
    off += len;
  }
  return out;
}

/** 一条轨道的采样表展开成数组：每个采样的文件偏移、大小、解码时间、时长、显示时间差、是不是关键帧 */
export function parseTrak(buf, trak) {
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


/* ── EBML ── */
const vint = (n, w) => {
  if (!w) { w = 1; while (n >= 2 ** (7 * w) - 1) w++; }
  const b = Buffer.alloc(w);
  for (let i = w - 1; i >= 0; i--) { b[i] = n % 256; n = Math.floor(n / 256); }
  b[0] |= 1 << (8 - w);
  return b;
};
const uint = (n, w) => {
  if (!w) { w = 1; while (n >= 2 ** (8 * w)) w++; }
  const b = Buffer.alloc(w);
  for (let i = w - 1; i >= 0; i--) { b[i] = n % 256; n = Math.floor(n / 256); }
  return b;
};
const el = (id, ...parts) => { const body = Buffer.concat(parts); return Buffer.concat([Buffer.from(id, "hex"), vint(body.length), body]); };
const f64 = (x) => { const b = Buffer.alloc(8); b.writeDoubleBE(x); return b; };
const str = (s) => Buffer.from(s, "utf8");

const AAC_RATES = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350];
/** esds 里的 { 编码类型, 解码器配置 } */
function esds(buf, b) {
  let p = b.body + 4;
  const desc = () => { const tag = buf[p++]; let len = 0; for (let i = 0; i < 4; i++) { const c = buf[p++]; len = (len << 7) | (c & 0x7f); if (!(c & 0x80)) break; } return { tag, len }; };
  let d = desc();
  if (d.tag !== 3) return null;
  const flags = buf[p + 2]; p += 3;
  if (flags & 0x80) p += 2;
  if (flags & 0x40) p += 1 + buf[p];
  if (flags & 0x20) p += 2;
  d = desc();
  if (d.tag !== 4) return null;
  const oti = buf[p]; p += 13;
  if (p >= b.end) return { oti, cfg: null };
  d = desc();
  return { oti, cfg: d.tag === 5 && p + d.len <= b.end ? Buffer.from(buf.subarray(p, p + d.len)) : null };
}

/** 这条轨道在 MKV 里怎么写（TrackEntry 里和编码有关的那几项）；不认识的编码返回 null */
function codecOf(buf, t) {
  const e = t.stsd.body + 8, four = buf.toString("latin1", e + 4, e + 8), end = e + u32(buf, e);
  const kids = (from) => { const m = {}; try { for (const c of boxes(buf, from, end)) m[c.type] ??= c; } catch {} return m; };
  if (t.kind === "vide") {
    const k = kids(e + 86), w = buf.readUInt16BE(e + 32), h = buf.readUInt16BE(e + 34);
    if (k.dvcC || k.dvvC || k.dvwC) return null;                                              // 杜比视界的配置 MKV 这边没写，给原文件
    const cfg = four === "avc1" || four === "avc3" ? k.avcC : four === "hvc1" || four === "hev1" ? k.hvcC : null;
    if (!cfg || !w || !h) return null;
    // 像素不是正方形的（pasp）：写上显示宽度
    const ph = k.pasp ? u32(buf, k.pasp.body) : 1, pv = k.pasp ? u32(buf, k.pasp.body + 4) : 1;
    const dw = ph && pv && ph !== pv ? Math.max(1, Math.round(w * ph / pv)) : w;
    return [el("86", str(k.avcC === cfg ? "V_MPEG4/ISO/AVC" : "V_MPEGH/ISO/HEVC")), el("63a2", buf.subarray(cfg.body, cfg.end)), el("e0", el("b0", uint(w)), el("ba", uint(h)), ...(dw !== w ? [el("54b0", uint(dw)), el("54ba", uint(h))] : []))];
  }
  const ver = buf.readUInt16BE(e + 16);
  if (ver > 1) return null;
  let k = kids(e + (ver === 1 ? 52 : 36));
  if (!k.esds && k.wave) k = { ...k, ...Object.fromEntries([...boxes(buf, k.wave.body, k.wave.end)].map((c) => [c.type, c])) };
  let ch = buf.readUInt16BE(e + 24), rate = buf.readUInt16BE(e + 32), id, priv = null;
  if (four === "ac-3") id = "A_AC3";
  else if (four === "ec-3") id = "A_EAC3";
  else if (four === ".mp3") id = "A_MPEG/L3";
  else if (four === "mp4a" && k.esds) {
    const d = esds(buf, k.esds);
    if (!d) return null;
    if (d.oti === 0x69 || d.oti === 0x6b) id = "A_MPEG/L3";
    else if ((d.oti === 0x40 || (d.oti >= 0x66 && d.oti <= 0x68)) && d.cfg?.length >= 2) {
      id = "A_AAC"; priv = d.cfg;
      const sfi = ((d.cfg[0] & 7) << 1) | (d.cfg[1] >> 7), c = (d.cfg[1] >> 3) & 15;
      if (AAC_RATES[sfi]) rate = AAC_RATES[sfi];
      if (c >= 1 && c <= 6) ch = c; else if (c === 7) ch = 8;
    } else return null;
  } else return null;
  if (!rate || !ch) return null;
  return [el("86", str(id)), ...(priv ? [el("63a2", priv)] : []), el("e1", el("b5", f64(rate)), el("9f", uint(ch)))];
}

/** 剪辑表（edts）换算成「显示时间要加多少」（轨道时间单位）；太复杂的返回 null */
export function editShift(buf, t, movieScale) {
  const elst = t.edts && child(buf, t.edts, "elst");
  if (!elst) return 0;
  const v1 = buf[elst.body] === 1, n = u32(buf, elst.body + 4);
  let delay = 0, media = null;
  for (let i = 0, p = elst.body + 8; i < n; i++, p += v1 ? 20 : 12) {
    const dur = v1 ? Number(buf.readBigUInt64BE(p)) : u32(buf, p), mt = v1 ? Number(buf.readBigInt64BE(p + 8)) : buf.readInt32BE(p + 4);
    if (mt < 0) { if (media !== null) return null; delay += dur; }
    else { if (media !== null) return null; media = mt; }
  }
  return delay / movieScale * t.timescale - (media ?? 0);
}

/** 同一时刻，画面和声音在文件里最远隔多少字节 */
export function apart(v, a) {
  const secs = (t, i) => t.dts[i] / t.timescale;
  let far = 0;
  for (let i = 0, j = 0; i < v.n; i++) {
    if (i && v.dts[i] < v.dts[i - 1]) return 0;
    while (j + 1 < a.n && secs(a, j + 1) <= secs(v, i)) j++;
    if (i % 24 === 0) far = Math.max(far, Math.abs(v.off[i] - a.off[j]));
  }
  return far;
}
/** 隔得比这远就按时间重排（见 build）。播放器顺着往后多读两三 MB 不碍事，再远就要来回跳着读了 */
export const FAR = 3 << 20;

/** 读文件、排出 Cluster。做不了（不是普通 MP4、已经是分片的、不认识的编码…）返回 null */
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
  const movieScale = u32(buf, mvhd.body + (buf[mvhd.body] === 1 ? 20 : 12));
  const all = [];
  for (const b of boxes(buf, moov.body, moov.end)) if (b.type === "trak") { const t = parseTrak(buf, b); if (t && t.n) all.push(t); }
  const video = all.find((t) => t.kind === "vide");
  if (!video || !movieScale) return null;
  // 画面旋转（手机竖拍）MKV 里没有通用的写法，给原文件
  const mx = video.tkhd.body + (buf[video.tkhd.body] === 1 ? 52 : 40);
  if (u32(buf, mx) !== 0x10000 || u32(buf, mx + 4) !== 0 || u32(buf, mx + 12) !== 0 || u32(buf, mx + 16) !== 0x10000) return null;
  const tracks = [];
  for (const t of [video, ...all.filter((t) => t.kind === "soun")]) {
    t.codec = codecOf(buf, t);
    t.shift = editShift(buf, t, movieScale);
    if (t === video && (!t.codec || t.shift === null)) return null;
    if (!t.codec || t.shift === null || tracks.length >= 100) continue;   // 不认识的音轨不带（它的字节也不发）
    for (let i = 0; i < t.n; i++) {
      if (t.size[i] >= 0x0ffffff0 || t.off[i] + t.size[i] > fileSize) throw new Error("采样在文件之外");
      if (i && t.off[i] < t.off[i - 1]) return null;
    }
    tracks.push(t);
  }
  // 片头被剪辑表剪掉一截的（第一个关键帧的显示时间小于 0）：整体往后挪，把剪掉的那几帧也放出来，音画照样对齐
  let lead = 0;
  for (let i = 0; i < video.n; i++) lead = Math.min(lead, (video.dts[i] + video.cto[i] + video.shift) / video.timescale);
  for (const t of tracks) t.ms = (i) => Math.round(((t.dts[i] + t.cto[i] + t.shift) / t.timescale - lead) * 1000);

  // 所有轨道的采样按文件里的先后排成一列（读原文件就是顺着读）；显示时间小于 0 的（音频的预卷）不要。
  // 有的片子声音和画面在文件里隔着几百 MB（先放完一大段画面再放声音）：照文件的先后排，播放器要在两处之间来回跳着读，
  // 每跳一次就断开重来，拖一次进度等上六到十秒（实测，局域网）。这种按时间排：每一帧画面旁边就是它那一刻的声音，
  // 读原文件时两处同时读（见 assemble），对播放器来说和正常的片子一样
  const byTime = tracks.slice(1).some((t) => apart(video, t) >= FAR);
  const place = byTime ? (t, i) => (t.dts[i] + t.shift) / t.timescale : (t, i) => t.off[i];
  let N = 0;
  for (const t of tracks) N += t.n;
  const sOff = new Float64Array(N), sSize = new Uint32Array(N), sMs = new Int32Array(N), sTrk = new Uint8Array(N), sKey = new Uint8Array(N);
  const cFrom = [], cTs = [], cKey = [], cCue = [];
  const at = tracks.map(() => 0);
  let n = 0, lastCut = null, durMs = 0, vMs = null, vEnd = 0;
  for (;;) {
    let b = -1;
    for (let k = 0; k < tracks.length; k++) if (at[k] < tracks[k].n && (b < 0 || place(tracks[k], at[k]) < place(tracks[b], at[b]))) b = k;
    if (b < 0) break;
    const t = tracks[b], i = at[b]++, ms = t.ms(i);
    if (ms < 0) continue;
    const open = (key, cue) => { cFrom.push(n); cTs.push(ms); cKey.push(key); cCue.push(cue); };
    if (t === video) {
      const d = t.dts[i];
      // 从关键帧切，每个 Cluster 至少 2 秒；关键帧太稀的 30 秒强行切一刀（那一刀不进目录）
      if (lastCut === null || (t.sync[i] && d - lastCut >= MIN_CLUSTER_SEC * t.timescale) || d - lastCut >= MAX_CLUSTER_SEC * t.timescale) {
        if (lastCut === null && cFrom.length) { cKey[0] = t.sync[i]; cCue[0] = ms; }   // 文件最前面先放了几个声音采样
        else open(t.sync[i], ms);
        lastCut = d;
      }
      vMs = ms; vEnd = ms + t.dur[i] * 1000 / t.timescale;
    } else {
      // 声音离它旁边的画面太远（时间表本身就对不上）：播放器顺着读会一直等不到声音，不做（给原文件）
      if (vMs !== null && (ms < vMs - 30000 || ms > vEnd + 30000)) return null;
      if (!cFrom.length) open(0, 0);
    }
    // 块里的时间是相对 Cluster 的 16 位毫秒数：一帧画面停很久的片子（幻灯片式的），声音隔 30 秒另起一个 Cluster
    if (Math.abs(ms - cTs[cTs.length - 1]) > 30000) open(0, 0);
    sOff[n] = t.off[i]; sSize[n] = t.size[i]; sMs[n] = ms; sTrk[n] = b + 1; sKey[n] = t === video ? t.sync[i] : 1;
    durMs = Math.max(durMs, ms + t.dur[i] * 1000 / t.timescale);
    n++;
  }
  if (!cTs.length) return null;
  const nf = cFrom.length;
  cFrom.push(n);
  const cLen = new Float64Array(nf);
  for (let k = 0; k < nf; k++) {
    let len = 22;
    for (let i = cFrom[k]; i < cFrom[k + 1]; i++) { if (Math.abs(sMs[i] - cTs[k]) > 32000) return null; len += 9 + sSize[i]; }
    cLen[k] = len;
  }

  const ebml = el("1a45dfa3", el("4286", uint(1)), el("42f7", uint(1)), el("42f2", uint(4)), el("42f3", uint(8)), el("4282", str("matroska")), el("4287", uint(4)), el("4285", uint(2)));
  const info = el("1549a966", el("2ad7b1", uint(1000000)), el("4489", f64(durMs)), el("4d80", str("hazel")), el("5741", str("hazel")));
  const entries = tracks.map((t, k) => {
    const lp = t.mdhd.body + (buf[t.mdhd.body] === 1 ? 32 : 20), lv = buf.readUInt16BE(lp);
    const lang = lv && lv < 0x8000 ? String.fromCharCode(...[10, 5, 0].map((s) => ((lv >> s) & 31) + 0x60)) : "";
    const frame = t === video ? Math.round(t.dur[t.n >> 1] * 1e9 / t.timescale) : 0;
    return el("ae", el("d7", uint(k + 1)), el("73c5", uint(k + 1)), el("83", uint(t === video ? 1 : 2)), el("9c", uint(0)),
      el("88", uint(t === video || t === tracks[1] ? 1 : 0)), ...(/^[a-z]{3}$/.test(lang) && lang !== "und" ? [el("22b59c", str(lang))] : []),
      ...(frame ? [el("23e383", uint(frame))] : []), ...t.codec);
  });
  const trackEl = el("1654ae6b", ...entries);
  const keyed = []; for (let k = 0; k < nf; k++) if (cKey[k]) keyed.push(k);
  const segStart = ebml.length + 12;
  const headLen = segStart + info.length + trackEl.length + 12 + keyed.length * 23;
  const cOff = new Float64Array(nf + 1);
  cOff[0] = headLen;
  for (let k = 0; k < nf; k++) cOff[k + 1] = cOff[k] + cLen[k];
  const cues = Buffer.concat([Buffer.from("1c53bb6b", "hex"), vint(keyed.length * 23, 8), ...keyed.map((k) =>
    Buffer.concat([Buffer.from("bb95b386", "hex"), uint(cCue[k], 6), Buffer.from("b78bf78101f186", "hex"), uint(cOff[k] - segStart, 6)]))]);
  const head = Buffer.concat([ebml, Buffer.from("18538067", "hex"), vint(cOff[nf] - segStart, 8), info, trackEl, cues]);
  if (head.length !== headLen) throw new Error("开头的长度算错了");
  return { file, byTime, size: cOff[nf], head, nf, cOff, cFrom: Uint32Array.from(cFrom), cTs: Float64Array.from(cTs), sOff: sOff.subarray(0, n), sSize, sMs, sTrk, sKey };
}

const plans = new Map();   // key -> { job, bytes }；按最近用过的排，最久没用的先丢
// 索引留在内存里的上限（一部片约 4MB，两小时的约 10MB）。丢掉的下回要重新读、重新排，网络盘上要 0.15～0.5 秒，
// 正好赶上跳转就是多等这么久，所以能多留就多留：内存的四十分之一，最多 192MB；再小的机器也留最近 6 部
const KEEP_BYTES = Math.min(192 << 20, os.totalmem() / 40), KEEP_MIN = 6;
/** 返回 { size, … } 给 sendVmkv 用；做不了返回 null。key 要随文件大小和修改时间变 */
export function vmkvPlan(file, key) {
  const hit = plans.get(key);
  if (hit) { plans.delete(key); plans.set(key, hit); return hit.job; }
  // 存的是「正在算」的那一份：App 打开一部片时会同时发几个请求，只算一次
  const e = { bytes: 0, job: null };
  e.job = build(file).catch((err) => {
    if (err?.code && plans.get(key) === e) plans.delete(key);   // 读盘出错（网络盘一时不通）：不记，下回再试
    return null;
  });
  plans.set(key, e);
  e.job.then((p) => {
    if (p) e.bytes = p.head.length + p.sMs.length * 18;
    let sum = 0; for (const x of plans.values()) sum += x.bytes;
    for (const [k, x] of plans) { if (sum <= KEEP_BYTES || plans.size <= KEEP_MIN) break; if (x !== e) { plans.delete(k); sum -= x.bytes; } }
  });
  return e.job;
}

async function readAt(fd, buf, pos) {
  for (let got = 0; got < buf.length;) {
    const { bytesRead } = await fd.read(buf, got, buf.length - got, pos + got);
    if (!bytesRead) throw new Error("原文件读不到这么多");
    got += bytesRead;
  }
}
/** 采样 [i, j) 拼成一段：每个采样 9 字节的块头 + 原文件里的字节。原文件里挨得近的一次读出来；
 *  隔得远的（按时间重排过的片子，声音在另一处）各条轨道自己连着的并成一截，几截同时读。
 *  fdOf：每条轨道各用一个打开的文件——系统的预读是跟着打开的文件走的，两处轮着读同一个会互相打断 */
async function assemble(fdOf, plan, k, i, j, bytes) {
  const out = Buffer.allocUnsafe(bytes);
  let lo = Infinity, hi = 0;
  for (let s = i; s < j; s++) { lo = Math.min(lo, plan.sOff[s]); hi = Math.max(hi, plan.sOff[s] + plan.sSize[s]); }
  const runs = [], last = [], of = new Array(j - i);
  if (hi - lo <= bytes * 2 + 262144) { runs.push({ lo, hi, trk: plan.sTrk[i] }); of.fill(runs[0]); }
  else for (let s = i; s < j; s++) {
    const a = plan.sOff[s], e = a + plan.sSize[s], r = last[plan.sTrk[s]];
    if (r && a >= r.lo && a <= r.hi + 262144) { r.hi = Math.max(r.hi, e); of[s - i] = r; }
    else runs.push(of[s - i] = last[plan.sTrk[s]] = { lo: a, hi: e, trk: plan.sTrk[s] });
  }
  await Promise.all(runs.map(async (r) => readAt(await fdOf(r.trk), r.buf = Buffer.allocUnsafe(r.hi - r.lo), r.lo)));
  for (let s = i, p = 0; s < j; s++) {
    const size = plan.sSize[s], r = of[s - i];
    out[p] = 0xa3; out.writeUInt32BE((0x10000000 | (size + 4)) >>> 0, p + 1);
    out[p + 5] = 0x80 | plan.sTrk[s]; out.writeInt16BE(plan.sMs[s] - plan.cTs[k], p + 6); out[p + 8] = plan.sKey[s] ? 0x80 : 0;
    r.buf.copy(out, p + 9, plan.sOff[s] - r.lo, plan.sOff[s] - r.lo + size);
    p += 9 + size;
  }
  return out;
}

/** 画面的关键帧都在第几秒（网页里拖动时落到它前面最近的一个，不用等中间那一截）。画面总是第一条轨道 */
export function keyTimes(plan) {
  const out = [];
  for (let i = 0; i < plan.sOff.length; i++) if (plan.sTrk[i] === 1 && plan.sKey[i]) out.push(plan.sMs[i] / 1000);
  return out;
}

/** 按 Range 把虚拟文件发出去 */
export function sendVmkv(req, res, plan, extra = {}) {
  const range = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range || "");
  let start = 0, end = plan.size - 1, code = 200;
  if (range) {
    if (range[1]) start = +range[1];
    if (range[2]) end = Math.min(+range[2], end);
    if (!range[1] && range[2]) { start = Math.max(0, plan.size - +range[2]); end = plan.size - 1; }
    if (start > end || start >= plan.size) { res.writeHead(416, { "Content-Range": `bytes */${plan.size}`, "Content-Length": 0 }).end(); return; }
    code = 206;
  }
  res.writeHead(code, {
    "Content-Type": "video/x-matroska", "Content-Length": end - start + 1, "Accept-Ranges": "bytes", ...extra,
    ...(code === 206 && { "Content-Range": `bytes ${start}-${end}/${plan.size}` }),
  });
  if (req.method === "HEAD") return res.end();
  let closed = false;
  res.on("close", () => { closed = true; });
  const write = (b) => new Promise((ok) => { if (closed) return ok(); if (res.write(b)) ok(); else { const done = () => { res.off("drain", done); res.off("close", done); ok(); }; res.on("drain", done); res.on("close", done); } });
  (async () => {
    let pos = start;
    const fds = new Map(), fdOf = (trk) => { const n = plan.byTime ? trk : 0; if (!fds.has(n)) fds.set(n, fsp.open(plan.file, "r")); return fds.get(n); };
    // 发 b（它在虚拟文件里从 v 开始）落在 [pos, end] 里的那一截
    const emit = async (b, v) => { if (v + b.length <= pos || v > end) return; const part = b.subarray(Math.max(0, pos - v), Math.min(b.length, end + 1 - v)); await write(part); pos += part.length; };
    try {
      await emit(plan.head, 0);
      let k = 0;
      for (let a = 0, b = plan.nf - 1; a <= b;) { const m = (a + b) >> 1; if (plan.cOff[m] <= pos) { k = m; a = m + 1; } else b = m - 1; }
      // 一截一截地读原文件、拼好、发出去。只读用得着的：从盖住 pos 的那个采样开始，到请求要的末尾为止——
      // App 取数据是一小块一小块要的（几十 KB 一个请求，同时十几个），每个请求都读满 1MB 的话，盘要多读十几倍，
      // 网络盘上每个请求还要多等十来毫秒。头一截只读 64KB：第一个字节早点出去；之后 1MB 一截
      let cap = 64 << 10;
      for (; pos <= end && !closed && k < plan.nf; k++) {
        let v = plan.cOff[k];
        if (pos < v + 22) {
          const h = Buffer.concat([Buffer.from("1f43b675", "hex"), vint(plan.cOff[k + 1] - v - 12, 8), Buffer.from("e788", "hex"), uint(plan.cTs[k], 8)]);
          await emit(h, v);
        }
        v += 22;
        for (let i = plan.cFrom[k], to = plan.cFrom[k + 1]; i < to && pos <= end && !closed;) {
          const one = 9 + plan.sSize[i];
          if (v + one <= pos) { v += one; i++; continue; }   // 这个采样整个在要的范围前面
          let j = i, bytes = 0;
          while (j < to && bytes < cap && v + bytes <= end) bytes += 9 + plan.sSize[j++];
          await emit(await assemble(fdOf, plan, k, i, j, bytes), v);
          v += bytes; i = j; cap = 1 << 20;
        }
      }
      res.end();
    } catch { res.destroy(); }
    finally { for (const f of fds.values()) f.then((x) => x.close()).catch(() => {}); }
  })();
}
