#!/usr/bin/env node
// 从 deploy/web/site 打出 Worker 的全部模块（写到 worker/dist，不进仓库）。
//   node deploy/web/worker/build.mjs     然后 node --test scripts/test-webworker.mjs
import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, extname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { gzipSync } from "node:zlib";

const here = dirname(fileURLToPath(import.meta.url)), site = join(here, "../site"), dist = join(here, "dist");
const HOME = { "/": "home.html" };
// /s/web 和 /s/ 是同一页：安卓上 /s/ 会直接进 App，App 要在浏览器里打开（一起看）就用它
const BOTH = { "/speed": "speed.html", "/benchmarks": "speed.html", "/s": "share.html", "/s/": "share.html", "/s/web": "share.html", "/s/library": "library.html" };
const GET = { "/": "index.html", "/index.html": "index.html", "/server": "server.html", "/join": "join.html", "/open-source": "open-source.html", "/ios-registered.html": "ios-registered.html", "/privacy.html": "privacy.html", "/support.html": "support.html" };
const hosts = { "hazel.direct": { ...HOME, ...BOTH }, "www.hazel.direct": { ...HOME, ...BOTH }, "get.hazel.direct": { ...GET, ...BOTH } };
const TYPE = { ".html": "text/html; charset=utf-8", ".js": "application/javascript; charset=utf-8", ".css": "text/css; charset=utf-8", ".json": "application/json", ".webp": "image/webp", ".woff2": "font/woff2" };
// 安卓 App Links：系统来查「这个域名认不认这个 App」。里面是发布证书的 SHA-256；Google Play 要是换证书重签，把它给的那条加进同一个数组，旧的留着
const LINKS = "assetlinks.json";
const ls = (d, re) => readdirSync(join(site, d)).filter((f) => re.test(f)).map((f) => (d ? d + "/" : "") + f).sort();
const statics = [...ls("", /\.(js|css)$/), ...ls("font", /\.woff2$/), ...ls("img", /\.webp$/)];
const html = [...new Set(Object.values(hosts).flatMap(Object.values))];

const read = (f) => readFileSync(join(site, f));
const sha = (b) => createHash("sha256").update(b).digest("hex");
// 页面里引用的脚本和样式都带上内容哈希：iOS Safari 会拿缓存里的旧脚本配新页面
const v = sha(Buffer.concat(statics.filter((f) => /\.(js|css)$/.test(f)).map(read))).slice(0, 10);
const stamp = (b) => Buffer.from(b.toString("utf8").replace(/((?:src|href)="(?:\.?\/)?[a-z-]+\.(?:js|css))"/g, `$1?v=${v}"`));

rmSync(dist, { recursive: true, force: true }); mkdirSync(dist, { recursive: true });
const imports = [], defs = [], id = new Map(), list = {};
for (const f of [...html, ...statics, LINKS]) {
  const raw = f.endsWith(".html") ? stamp(read(f)) : read(f), text = /\.(html|js|css)$/.test(f), n = "f" + id.size;
  const name = f.replace(/[^a-z0-9]+/g, "-") + ".bin";
  writeFileSync(join(dist, name), text ? gzipSync(raw, { level: 9 }) : raw);
  list[name] = "application/octet-stream"; id.set(f, n);
  imports.push(`import ${n} from "./${name}";`);
  defs.push(`const ${n}_ = { data: ${n}, type: ${JSON.stringify(TYPE[extname(f)])}, gzip: ${text}, tag: "${sha(raw).slice(0, 32)}" };`);
}
const map = (o) => `new Map([${Object.entries(o).map(([p, f]) => `["${p}", ${id.get(f)}_]`).join(", ")}])`;
writeFileSync(join(dist, "manifest.mjs"), [...imports, ...defs,
  `export const pages = new Map([${Object.entries(hosts).map(([h, m]) => `["${h}", ${map(m)}]`).join(", ")}]);`,
  `export const assets = ${map({ ...Object.fromEntries(statics.map((f) => ["/" + f, f])), ["/.well-known/" + LINKS]: LINKS })};`, ""].join("\n"));
writeFileSync(join(dist, "worker.mjs"), readFileSync(join(here, "worker.mjs")));
list["manifest.mjs"] = list["worker.mjs"] = "application/javascript+module";
writeFileSync(join(here, "dist.json"), JSON.stringify(list, null, 1));
const total = Object.keys(list).reduce((a, f) => a + gzipSync(readFileSync(join(dist, f))).length, 0);
if (total > 9.5e6) throw new Error(`打包后 ${total} 字节，Worker 上限是 10 MB`);
console.log(`${Object.keys(list).length} 个模块，压缩后 ${(total / 1e6).toFixed(2)} MB，脚本版本 ${v}`);
