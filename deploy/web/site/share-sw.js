// 把 /s/p/<标签页>/… 的请求接到那个标签页手里的直连通道上：<video> 以为自己在跟一台普通网站要文件，拖动、断点都照常。
// 只管 /s/ 下面的地址，不缓存任何东西。
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));
self.addEventListener("message", () => {}); // 页面每隔几秒叫一声，免得正放着就被浏览器收走
const WINDOW = 4 << 20; // 手里最多攒这么多没放的数据
self.addEventListener("fetch", (e) => {
  const u = new URL(e.request.url), m = u.origin === location.origin && /^\/s\/p\/([0-9a-f]+)(\/.*)$/.exec(u.pathname);
  if (m) e.respondWith(relay(e, m[1], m[2] + u.search));
});
// Safari 要把一次回应全收完才开始用：它一开口就要到片尾，几十 MB 收完前一直黑着。每次只给一小块，它用完会接着来要
const apple = /AppleWebKit/.test(navigator.userAgent) && !/Chrom|Android/.test(navigator.userAgent);
let last = -1, size = 0; // 接着要的越给越大，跳到别处的从小块开始：第一帧早点出来
function bite(r, moov) {
  const m = apple && /^bytes=(\d+)-(\d*)$/.exec(r); if (!m) return r;
  const a = +m[1], z = m[2] ? +m[2] : Infinity; if (z - a < 262144) return r;
  size = size && a === last + 1 ? Math.min(size * 2, 2 << 20) : 256 << 10; last = Math.min(z, a + size - 1);
  if (moov && a < moov[1] && last >= moov[0] && last < moov[1] - 1) last = Math.min(z, moov[1] - 1);
  return `bytes=${a}-${last}`;
}
// MP4 的目录（moov）在哪几个字节。目录不能切开给：Safari 收到半本就按半本放——只有声音、画面全黑（时间照走，也不报错），或者直接说放不了
const moovs = new Map();
async function findMoov(c, tab, path) {
  if (moovs.has(path)) return moovs.get(path);
  let at = 0;
  for (let i = 0; i < 8; i++) { // 一个盒子一个盒子跳过去；目录在开头的（服务器都会挪到开头）问一次就够
    const d = await peek(c, tab, path, at); if (!d) return null;
    for (let o = 0; ; ) {
      if (o + 16 > d.byteLength) { if (!o) return null; at += o; break; }
      const n = d.getUint32(o) === 1 ? Number(d.getBigUint64(o + 8)) : d.getUint32(o); if (n < 8) return null;
      if (d.getUint32(o + 4) === 0x6d6f6f76) { const r = [at + o, at + o + n]; moovs.set(path, r); return r; }
      o += n;
    }
  }
  return null;
}
const peek = (c, tab, path, at) => new Promise((ok) => { // 从 at 起看 64 个字节；不成就算了，照原来的给
  const ch = new MessageChannel(), b = new Uint8Array(64); let n = 0; setTimeout(ok, 5000, null);
  ch.port1.onmessage = ({ data: d }) => {
    if (d.status && d.status !== 206) { ch.port1.postMessage({ abort: true }); ok(null); }
    if (d.chunk) { const x = new Uint8Array(d.chunk).subarray(0, 64 - n); b.set(x, n); n += x.length; }
    if (d.end || d.fail) { ch.port1.close(); ok(d.end ? new DataView(b.buffer, 0, n) : null); }
  };
  c.postMessage({ tab, path, range: `bytes=${at}-${at + 63}`, credit: 65536 }, [ch.port2]);
});
const owners = new Map();
async function owner(tab) { // 哪个标签页的？Safari 的视频请求不说自己是谁发的，挨个问
  const known = owners.get(tab) && await self.clients.get(owners.get(tab)); if (known) return known;
  const all = await self.clients.matchAll({ type: "window" });
  return Promise.any(all.map((c) => new Promise((ok, no) => {
    const ch = new MessageChannel(); setTimeout(no, 2000);
    ch.port1.onmessage = () => { owners.set(tab, c.id); ok(c); }; c.postMessage({ who: tab }, [ch.port2]);
  }))).catch(() => null);
}
async function relay(e, tab, path) {
  const c = await owner(tab); if (!c) return new Response("", { status: 503 });
  const want = e.request.headers.get("range") || "", moov = apple && want ? await findMoov(c, tab, path) : null;
  const ch = new MessageChannel(), port = ch.port1;
  return new Promise((done) => {
    let ctl, granted = WINDOW, got = 0, over = false;
    const body = new ReadableStream({
      start(x) { ctl = x; },
      pull() { const want = got - (granted - WINDOW) - Math.max(0, WINDOW - ctl.desiredSize); if (want > 262144) { granted += want; port.postMessage({ more: want }); } },
      cancel() { over = true; port.postMessage({ abort: true }); port.close(); },
    }, new ByteLengthQueuingStrategy({ highWaterMark: WINDOW }));
    port.onmessage = ({ data: d }) => {
      if (over) return;
      if (d.status) return done(new Response(d.status === 416 || d.status === 204 ? null : body, { status: d.status, headers: d.headers }));
      if (d.chunk) { got += d.chunk.byteLength; try { ctl.enqueue(new Uint8Array(d.chunk)); } catch {} return; }
      over = true; port.close();
      if (d.end) { try { ctl.close(); } catch {} } else { try { ctl.error(new Error("lost")); } catch {} done(Response.error()); }
    };
    c.postMessage({ tab, path, range: bite(want, moov), credit: WINDOW }, [ch.port2]);
  });
}
