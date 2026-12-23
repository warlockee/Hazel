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
function bite(r) {
  const m = apple && /^bytes=(\d+)-(\d*)$/.exec(r); if (!m) return r;
  const a = +m[1], z = m[2] ? +m[2] : Infinity; if (z - a < 262144) return r;
  size = size && a === last + 1 ? Math.min(size * 2, 2 << 20) : 256 << 10; last = Math.min(z, a + size - 1);
  return `bytes=${a}-${last}`;
}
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
    c.postMessage({ tab, path, range: bite(e.request.headers.get("range") || ""), credit: WINDOW }, [ch.port2]);
  });
}
