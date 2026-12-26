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

const PAGES = ["https://hazel.direct/", "https://www.hazel.direct/", "https://hazel.direct/speed", "https://hazel.direct/s/", "https://hazel.direct/s/web", "https://hazel.direct/s/library", "https://hazel.direct/benchmarks", "https://get.hazel.direct/speed", "https://get.hazel.direct/benchmarks",
  ...["", "index.html", "server", "join", "open-source", "ios-registered.html", "privacy.html", "support.html", "s", "s/", "s/web", "s/library"].map((p) => "https://get.hazel.direct/" + p)];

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
      assert.match(new URL(u).pathname, /^\/(favicon\.png|apple-touch-icon\.png|latest\.json|server\.json|install\.sh|releases\/|gallery\/4k\/[0-3]\d-(day|night)\.webp$|ios\/enroll)/, "没有打进 Worker：" + u); return;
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
  for (const u of ["https://hazel.direct/s/", "https://hazel.direct/s/web", "https://hazel.direct/s/library", "https://get.hazel.direct/s/", "https://get.hazel.direct/s/web"]) {
    const r = await get(u), c = r.headers.get("content-security-policy");
    assert.match(c, /connect-src 'self' https:\/\/signal\.hazel\.direct;/); assert.match(c, /media-src 'self' blob:/); assert.match(c, /worker-src 'self'/); assert.match(c, /default-src 'none'; script-src 'self';/);
  }
  assert.doesNotMatch((await get("https://get.hazel.direct/")).headers.get("content-security-policy"), /signal|blob/);
  for (const h of ["hazel.direct", "get.hazel.direct"]) assert.equal(await (await get(`https://${h}/s/web`)).text(), await (await get(`https://${h}/s/`)).text());
  for (const f of ["share.js", "library.js", "share-link.js", "share-player.js", "share-ui.js", "share-config.js", "share-app.js", "share-sw.js", "hls.js"]) assert.match((await get("https://get.hazel.direct/" + f)).headers.get("content-type"), /javascript/);
});

test("安卓 App Links 的文件：两个域名都直接给出，是 application/json，不跳转；证书指纹的写法对", async () => {
  for (const h of ["hazel.direct", "get.hazel.direct"]) for (const o of [{}, gz, { method: "HEAD" }]) {
    const r = await get(`https://${h}/.well-known/assetlinks.json`, o); assert.notEqual(r, PASS, h);
    assert.equal(r.status, 200); assert.equal(r.headers.get("content-type"), "application/json"); assert.equal(r.headers.get("location"), null); assert.equal(r.headers.get("content-encoding"), null);
    if (o.method) continue;
    const [{ relation, target }] = await r.json();
    assert.deepEqual(relation, ["delegate_permission/common.handle_all_urls"]); assert.equal(target.namespace, "android_app"); assert.equal(target.package_name, "com.aimesh.player");
    assert.ok(target.sha256_cert_fingerprints.length); for (const x of target.sha256_cert_fingerprints) assert.match(x, /^([0-9A-F]{2}:){31}[0-9A-F]{2}$/);
  }
  assert.equal(await get("https://demo.hazel.direct/.well-known/assetlinks.json"), PASS);
});

test("分享页劝人用播放器的那一条：唤起 App 不用给 CSP 开口子；每种设备认得对", async () => {
  const page = await get("https://hazel.direct/s/"), c = page.headers.get("content-security-policy");
  assert.doesNotMatch(c, /hazel:|frame-src/); assert.match(await page.text(), /id="getapp" hidden/);
  Object.assign(globalThis, { document: { documentElement: {} }, location: { search: "" } });
  const { device } = await import(new URL("share-app.js", site)), is = (userAgent, more) => { const d = device({ userAgent, ...more }); return d.os + (d.chat ? "+chat" : ""); };
  const A = "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36", I = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Mobile/15E148 Safari/604.1", M = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15";
  assert.equal(is(A), "android"); assert.equal(is(A + " MQQBrowser/15.0"), "android"); assert.equal(is(A + " MicroMessenger/8.0.60"), "android+chat"); assert.equal(is(A + " QQ/9.1.0"), "android+chat"); assert.equal(is(A + " Weibo (vivo)"), "android+chat"); assert.equal(is(A.replace("Pixel 9", "Pixel 9; wv")), "android+chat");
  assert.equal(is(I), "ios"); assert.equal(is(I + " MicroMessenger/8.0.60"), "ios+chat"); assert.equal(is(M, { platform: "MacIntel", maxTouchPoints: 5 }), "ios"); assert.equal(is(M, { platform: "MacIntel" }), "mac");
  assert.equal(is("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"), "win"); assert.equal(is("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"), ""); assert.equal(is("Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36"), "");
});

test("牵线从本站转过去：只转 POST，地址和正文原样；别的方法、别的域名不管", async () => {
  const old = globalThis.fetch; let got; globalThis.fetch = (u, o) => ((got = [u, o]), new Response("{}"));
  try {
    for (const h of ["hazel.direct", "get.hazel.direct"]) {
      await get(`https://${h}/signal?s=abcdefghij`, { method: "POST", body: "{}", headers: { "cf-connecting-ip": "203.0.113.7" } });
      assert.equal(got[1].headers["x-hazel-client"], "203.0.113.7");
      assert.equal(got[0], "https://signal.hazel.direct/web?s=abcdefghij"); assert.equal(got[1].method, "POST"); assert.equal(await new Response(got[1].body).text(), "{}");
    }
    got = null; await get("https://demo.hazel.direct/signal?s=abcdefghij", { method: "POST", body: "{}" }); assert.ok(got[0] instanceof Request);
  } finally { globalThis.fetch = old; }
});
