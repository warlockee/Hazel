// 官网 Worker：真的把打好的包载进来跑一遍，查每个地址给的是不是那一份、页面里引用的东西是不是都在。不联网。
//   node deploy/web/worker/build.mjs && node --experimental-vm-modules --test scripts/test-webworker.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";
import { gunzipSync } from "node:zlib";

const dist = new URL("../deploy/web/worker/dist/", import.meta.url), site = new URL("../deploy/web/site/", import.meta.url);
const cache = new Map();
const load = (n) => cache.get(n) ?? cache.set(n, n.endsWith(".mjs")
  ? new vm.SourceTextModule(readFileSync(new URL(n, dist), "utf8"))
  : new vm.SyntheticModule(["default"], function () { this.setExport("default", new Uint8Array(readFileSync(new URL(n, dist))).buffer); })).get(n);
const main = load("worker.mjs");
await main.link((s) => load(s.slice(2))); await main.evaluate();
const PASS = Symbol("源站"); globalThis.fetch = () => PASS;
const get = (u, o = {}) => main.namespace.default.fetch(new Request(u, o), {}, { passThroughOnException() {} });
const gz = { headers: { "accept-encoding": "gzip" } };

const PAGES = ["https://hazel.direct/", "https://www.hazel.direct/", "https://hazel.direct/speed", "https://hazel.direct/s/", "https://hazel.direct/s/library", "https://hazel.direct/benchmarks", "https://get.hazel.direct/speed", "https://get.hazel.direct/benchmarks",
  ...["", "index.html", "server", "join", "open-source", "ios-registered.html", "privacy.html", "support.html", "s", "s/", "s/library"].map((p) => "https://get.hazel.direct/" + p)];

test("每个页面都给得出，压缩和不压缩内容一样，带查询也一样，304 和跳 https 都对", async () => {
  for (const u of PAGES) {
    const plain = await get(u), zip = await get(u + "?lang=zh", gz);
    assert.equal(plain.status, 200, u); assert.match(plain.headers.get("content-type"), /^text\/html/);
    assert.equal(plain.headers.get("content-encoding"), null); assert.equal(zip.headers.get("content-encoding"), "gzip");
    const a = Buffer.from(await plain.arrayBuffer()), b = Buffer.from(await zip.arrayBuffer());
    assert.ok(a.equals(gunzipSync(b)), u); assert.match(a.toString().slice(0, 40), /<!doctype html>/i);
    assert.equal((await get(u, { headers: { "if-none-match": plain.headers.get("etag") } })).status, 304);
    assert.equal((await get(u.replace("https", "http"))).headers.get("location"), u);
    assert.equal((await (await get(u, { method: "HEAD" })).arrayBuffer()).byteLength, 0);
    assert.equal(await get(u, { method: "POST" }), PASS);
    assert.match(plain.headers.get("content-security-policy"), /font-src 'self'/);
  }
});

test("页面、样式、脚本里引用的本站文件，在它自己那个域名下都取得到", async () => {
  const seen = new Set();
  const visit = async (u) => {
    const key = u.split("?")[0].split("#")[0]; if (seen.has(key)) return; seen.add(key);
    const r = await get(u); if (r === PASS) { // 交给源站的，只能是源站确实有的那几类
      assert.match(new URL(u).pathname, /^\/(favicon\.png|apple-touch-icon\.png|latest\.json|server\.json|install\.sh|releases\/|ios\/enroll)/, "没有打进 Worker：" + u); return;
    }
    if (!/text|javascript/.test(r.headers.get("content-type"))) return;
    const s = (await r.text()).replace(/"data:[^"]*"/g, '""').replace(/url\((["']?)data:.*?\1\)/g, "");
    const refs = [...s.matchAll(/(?:src|data-night|data-src)="([^"]+)"/g), ...s.matchAll(/<link[^>]+href="([^"]+)"/g), ...s.matchAll(/<a[^>]+href="((?:\/|\.\/|https:\/\/(?:get\.)?hazel\.direct)[^"]*)"/g), ...s.matchAll(/url\(["']?([^"')#]+)["']?\)/g), ...s.matchAll(/from\s*["'](\.\/[^"']+)["']/g)];
    for (const [, x] of refs) { const n = new URL(x.replace(/&amp;/g, "&"), u); if (/(^|\.)hazel\.direct$/.test(n.hostname) && !x.includes("${")) await visit(n.href); }
  };
  for (const u of PAGES) await visit(u);
  assert.ok(seen.size > 40, `只走到 ${seen.size} 个地址`);
});

test("安装包、清单、登记和不认识的地址都交给源站；仓库里的图和字原样给出", async () => {
  for (const p of ["latest.json", "server.json", "install.sh", "ios/enroll.mobileconfig", "releases/x.apk", "home.html", "nope", "__proto__", "constructor"]) assert.equal(await get("https://get.hazel.direct/" + p), PASS, p);
  assert.equal(await get("https://demo.hazel.direct/"), PASS);
  for (const f of ["font/hazel-han.woff2", "img/hero-day.webp"]) assert.ok(Buffer.from(await (await get("https://hazel.direct/" + f)).arrayBuffer()).equals(readFileSync(new URL(f, site))));
});

test("分享页和网页片库：只放行牵线服务和 blob；别的页面不变；脚本里 import 的都在", async () => {
  for (const u of ["https://hazel.direct/s/", "https://hazel.direct/s/library", "https://get.hazel.direct/s/"]) {
    const r = await get(u), c = r.headers.get("content-security-policy");
    assert.match(c, /connect-src 'self' https:\/\/signal\.hazel\.direct;/); assert.match(c, /media-src 'self' blob:/); assert.match(c, /worker-src 'self'/); assert.match(c, /default-src 'none'; script-src 'self';/);
  }
  assert.doesNotMatch((await get("https://get.hazel.direct/")).headers.get("content-security-policy"), /signal|blob/);
  for (const f of ["share.js", "library.js", "share-link.js", "share-player.js", "share-ui.js", "share-config.js", "share-sw.js", "hls.js"]) assert.match((await get("https://get.hazel.direct/" + f)).headers.get("content-type"), /javascript/);
});
