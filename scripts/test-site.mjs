// 下载站响应头 / Range / 目录访问 / 哈希一致性检查，对真实运行的 nginx 发请求。
//   node scripts/test-site.mjs                              # 默认 https://get.hazel.direct
//   SITE_URL=http://192.168.68.112:17690 node scripts/test-site.mjs
// 前提：站点上已经发布过至少一个版本（latest.json 存在）。
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const base = (process.env.SITE_URL || "https://get.hazel.direct").replace(/\/$/, "");
const get = (path, headers = {}, method = "GET") => fetch(base + path, { method, headers, redirect: "manual" });

test("首页：HTML、不缓存、安全头", async () => {
  const r = await get("/");
  assert.equal(r.status, 200);
  assert.match(r.headers.get("content-type"), /text\/html/);
  assert.match(r.headers.get("cache-control"), /no-cache/);
  assert.equal(r.headers.get("x-content-type-options"), "nosniff");
  assert.equal(r.headers.get("x-frame-options"), "DENY");
  assert.match(r.headers.get("content-security-policy"), /default-src 'none'/);
  const html = await r.text();
  assert.ok(html.includes("下载安卓版") && html.includes("怎么安装"));
  assert.ok(html.includes('data-en="Download for Android"'), "带英文文案");
  assert.ok(!/https?:\/\/(?!(get\.)?hazel\.direct\/)[^"'\s)]+/.test(html.replace(/xmlns='http:\/\/www\.w3\.org[^']*'/g, "").replace(/http:\/\/www\.w3\.org\/2000\/svg/g, "")), "页面不引用外部地址");
});

test("latest.json：永不缓存、JSON、结构正确", async () => {
  const r = await get("/latest.json");
  assert.equal(r.status, 200);
  assert.match(r.headers.get("content-type"), /application\/json/);
  assert.match(r.headers.get("cache-control"), /no-store/);
  assert.equal(r.headers.get("etag"), null);
  const j = await r.json();
  const a = j.android;
  assert.ok(a && /^\d+\.\d+\.\d+$/.test(a.version) && a.versionCode > 0 && /^[0-9a-f]{64}$/.test(a.sha256) && a.size > 0);
  assert.ok("ios" in j && "macos" in j);
});

test("APK：类型 / 附件文件名 / 长缓存 / Range / 哈希与清单一致", async () => {
  const j = await (await get("/latest.json")).json();
  const a = j.android;
  const u = new URL(a.url, base + "/latest.json");
  const apkUrl = u.pathname + u.search;
  const head = await get(apkUrl, {}, "HEAD");
  assert.equal(head.status, 200);
  assert.equal(head.headers.get("content-type"), "application/vnd.android.package-archive");
  assert.equal(head.headers.get("content-disposition"), `attachment; filename="${u.pathname.split("/").pop()}"`);
  assert.match(head.headers.get("cache-control"), /max-age=31536000/);
  assert.match(head.headers.get("cache-control"), /immutable/);
  assert.equal(head.headers.get("accept-ranges"), "bytes");
  assert.equal(Number(head.headers.get("content-length")), a.size);
  // 断点续传
  const part = await get(apkUrl, { Range: "bytes=100-199" });
  assert.equal(part.status, 206);
  assert.equal(part.headers.get("content-range"), `bytes 100-199/${a.size}`);
  assert.equal((await part.arrayBuffer()).byteLength, 100);
  const tail = await get(apkUrl, { Range: "bytes=-50" });
  assert.equal(tail.status, 206);
  assert.equal((await tail.arrayBuffer()).byteLength, 50);
  const bad = await get(apkUrl, { Range: `bytes=${a.size + 10}-` });
  assert.equal(bad.status, 416);
  // 整包：哈希与清单一致（也验证没有被压缩改写）
  const full = await get(apkUrl, { "Accept-Encoding": "gzip" });
  assert.equal(full.status, 200);
  assert.equal(full.headers.get("content-encoding"), null);
  const buf = Buffer.from(await full.arrayBuffer());
  assert.equal(buf.length, a.size);
  assert.equal(createHash("sha256").update(buf).digest("hex"), a.sha256);
  assert.equal(buf.subarray(0, 2).toString(), "PK");
});

test("不列目录、不暴露别的路径", async () => {
  for (const p of ["/releases/", "/releases", "/srv/", "/../etc/passwd", "/nginx.conf", "/releases/Other-9.9.9.apk", "/releases/evil.txt", "/site/index.html"]) {
    const r = await get(p);
    assert.ok([301, 400, 403, 404].includes(r.status), `${p} → ${r.status}`);
    assert.doesNotMatch(await r.text(), /Index of|autoindex/i);
  }
});

test("邀请页 /join：HTML、不缓存、join.js 带版本号、链接解析", async () => {
  const r = await get("/join");
  assert.equal(r.status, 200);
  assert.match(r.headers.get("content-type"), /text\/html/);
  assert.match(r.headers.get("cache-control"), /no-cache/);
  assert.match(r.headers.get("content-security-policy"), /default-src 'none'/);
  const html = await r.text();
  const js = /src="(join\.js\?v=[0-9a-f]{10})"/.exec(html);
  assert.ok(js, "join.js 带内容哈希");
  const src = await (await get("/" + js[1])).text();
  assert.ok(src.includes("parseInvite") && src.includes("hazel://connect"));
  const { parseInvite } = await import("data:text/javascript," + encodeURIComponent(src.replace(/^import .*$/gm, "").replace(/^/, "const qrSvg = () => '', t = (z) => z;\n").replace(/^const inv[\s\S]*$/m, "")));
  assert.deepEqual(parseInvite("#s=" + encodeURIComponent("http://192.168.1.10:17680/") + "&c=abcd-efgh-2345"), { server: "http://192.168.1.10:17680", code: "ABCDEFGH2345" });
  assert.equal(parseInvite("#s=javascript%3Aalert(1)&c=ABCDEFGH2345"), null, "只认 http/https 地址");
  assert.equal(parseInvite("#s=https%3A%2F%2Fa.b&c=123"), null, "连接码必须 12 位");
});

test("搭服务器页 /server：HTML、server.js 带版本号；清单四个平台齐全，下载地址带内容指纹，公网给的大小和清单一致", async () => {
  const r = await get("/server");
  assert.equal(r.status, 200);
  assert.match(r.headers.get("content-type"), /text\/html/);
  assert.match(r.headers.get("cache-control"), /no-cache/);
  const html = await r.text();
  assert.ok(/src="server\.js\?v=[0-9a-f]{10}"/.test(html), "server.js 带内容哈希");
  assert.ok(html.includes("install.sh") && html.includes('id="win-btn"') && html.includes('id="mac-btn"'));
  const sh = await get("/install.sh");
  assert.equal(sh.status, 200);
  assert.match(sh.headers.get("content-type"), /text\/plain/);
  assert.ok((await sh.text()).startsWith("#!/bin/sh"));
  const m = await get("/server.json");
  assert.equal(m.status, 200);
  assert.match(m.headers.get("cache-control"), /no-cache/);
  const { files } = await m.json();
  for (const k of ["linux-x64", "linux-arm64", "win-x64", "macos"]) {
    const f = files[k];
    assert.ok(f && /^\d+\.\d+\.\d+$/.test(f.version) && /^[0-9a-f]{64}$/.test(f.sha256) && f.size > 50e6, k);
    // 同一个版本号会重发：地址里不带内容指纹的话，CDN 和浏览器给的还是旧包（校验对不上，install.sh 拒装）
    assert.equal(f.url.split("?h=")[1], f.sha256.slice(0, 12), `${k} 的下载地址要带内容指纹`);
    const head = await get("/" + f.url, {}, "HEAD");
    assert.equal(head.status, 200, k);
    assert.equal(Number(head.headers.get("content-length")), f.size, `${k}：公网给的大小和清单不一样（多半是 CDN 还留着旧包）`);
    assert.match(head.headers.get("content-disposition"), /^attachment; filename="[\w.-]+"$/);
    const part = await get("/" + f.url, { Range: "bytes=0-1023" });
    assert.equal(part.status, 206);
    assert.equal((await part.arrayBuffer()).byteLength, 1024);
  }
});

test("宣传页 hazel.direct：首页就是速度页，不缓存、speed.js 带版本号，线上的数字就是仓库里那一份；下载站的 /speed 转过去，下载站首页有入口", async () => {
  const site = (process.env.SPEED_URL || "https://hazel.direct").replace(/\/$/, "");
  const r = await fetch(site + "/", { redirect: "manual" });
  assert.equal(r.status, 200);
  assert.match(r.headers.get("content-type"), /text\/html/);
  assert.match(r.headers.get("cache-control"), /no-cache/);
  assert.match(r.headers.get("content-security-policy"), /default-src 'none'/);
  const html = await r.text();
  assert.ok(/src="speed\.js\?v=[0-9a-f]{10}"/.test(html), "speed.js 带内容哈希");
  assert.ok(html.includes("这些数字不说明什么") && html.includes("What these numbers don&#x27;t show"), "「不说明什么」那一节中英文都在");
  assert.ok(html.includes("我们没赢的地方"), "输的地方写在页面上");
  for (const f of ["speed.js", "speed-data.js", "lang.js"]) {
    const s = await fetch(`${site}/${f}`);
    assert.equal(s.status, 200, f);
    assert.match(s.headers.get("content-type"), /javascript/);
    assert.equal(await s.text(), readFileSync(new URL(`../deploy/web/site/${f}`, import.meta.url), "utf8"), `线上的 ${f} 和仓库里的不一样：重新部署下载站`);
  }
  // 宣传页上别的地址一律送回下载站（不在两个域名上各放一份）
  const other = await fetch(site + "/server", { redirect: "manual" });
  assert.equal(other.status, 302);
  assert.equal(other.headers.get("location"), "https://get.hazel.direct/server");
  const old = await get("/speed");
  assert.equal(old.status, 301);
  assert.equal(old.headers.get("location"), "https://hazel.direct/");
  const home = await (await get("/")).text();
  assert.ok(home.includes('href="https://hazel.direct/"'), "下载站首页有到宣传页的入口");
  assert.ok(home.includes('id="download"') && home.includes('src="img/app-player.jpg"'), "下载站首页：产品展示 + 下载");
  assert.equal((await get("/img/app-player.jpg")).headers.get("content-type"), "image/jpeg");
});

test("开源说明页 /open-source：FFmpeg 的声明、表里的版本就是编译脚本里钉住的、源码包能下且大小对得上；两个下载页都有入口", async () => {
  const r = await get("/open-source");
  assert.equal(r.status, 200);
  assert.match(r.headers.get("content-type"), /text\/html/);
  assert.match(r.headers.get("cache-control"), /no-cache/);
  const html = await r.text();
  assert.ok(html.includes("本软件使用了") && html.includes("This software uses code of") && html.includes("https://ffmpeg.org"), "FFmpeg 的声明，中英都有");
  // 表：库名 → 那一格里出现的版本号（安卓和桌面版本不一样的库，一格里写了两个）
  const norm = (s) => s.toLowerCase().replace(/^gnu /, "").replace(/[\s-]/g, "");
  const rows = new Map([...html.matchAll(/<tr><td>([^<]+)<\/td><td>(.*?)<\/td>/g)].map((m) => [norm(m[1]), m[2].replace(/data-en="[^"]*"/g, "").match(/\d+(\.\d+)+/g)]));
  let pins = 0;
  for (const s of ["desktop", "android"]) {
    for (const m of readFileSync(new URL(`libmpv/${s}/build.sh`, import.meta.url), "utf8").matchAll(/^\s*get\s+(\S+)\s+(\S+)\s+https:/gm)) {
      const v = m[2].replace(/^(VER-|v|n)/, "").replaceAll("-", ".");
      assert.ok(rows.get(norm(m[1]))?.includes(v), `${s} 的 ${m[1]} ${v} 在表里`);
      pins++;
    }
  }
  assert.ok(pins >= 20, "编译脚本里的版本读到了");
  const a = html.match(/href="(\/releases\/hazel-libmpv-source-[0-9a-f]+\.tar\.xz)" data-size="(\d+)"/);
  assert.ok(a, "页面里有源码包的链接");
  const head = await get(a[1], {}, "HEAD");
  assert.equal(head.status, 200);
  assert.equal(Number(head.headers.get("content-length")), Number(a[2]));
  assert.match(head.headers.get("content-disposition"), /^attachment; filename="hazel-libmpv-source-/);
  const part = await get(a[1], { Range: "bytes=0-5" });
  assert.equal(part.status, 206);
  assert.deepEqual([...new Uint8Array(await part.arrayBuffer())], [0xfd, 0x37, 0x7a, 0x58, 0x5a, 0x00], "是 xz 文件");
  for (const p of ["/", "/server"]) assert.ok((await (await get(p)).text()).includes('href="/open-source"'), `${p} 有到开源说明页的入口`);
});
