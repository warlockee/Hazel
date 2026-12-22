// 「速度」页（deploy/web/site/speed.html）上的数字和说法，对着测速的原始结果和服务端的规则查一遍。不联网，只看仓库里的文件。
//   node --test scripts/test-speedpage.mjs
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const at = (p) => new URL("../" + p, import.meta.url);
const html = readFileSync(at("deploy/web/site/speed.html"), "utf8");
const js = readFileSync(at("deploy/web/site/speed.js"), "utf8");
const data = readFileSync(at("deploy/web/site/speed-data.js"), "utf8");
const D = JSON.parse(data.slice(data.indexOf("export default ") + 15).replace(/;\s*$/, ""));
const main = html.slice(html.indexOf("<main"), html.indexOf("</main>"));
const tokens = (s) => (s.match(/\{[\w.-]+\}/g) || []).map((x) => x.slice(1, -1));
const unescape = (s) => s.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&#x27;/g, "'").replace(/&amp;/g, "&");

test("页面用的数字就是从原始测速结果算出来的那一份", () => {
  execFileSync("python3", ["scripts/bench/speedpage.py", "--check"], { cwd: at("."), stdio: "pipe" });
});

test("正文里的 {记号} 都有数可填；中文和英文用的是同一批数；没有落在填不到的地方的记号", () => {
  let seen = 0;
  for (const m of main.matchAll(/<(\w+)\b([^>]*\bdata-fill\b[^>]*)>([\s\S]*?)<\/\1>/g)) {
    // 页面默认英文，中文在 data-zh 里
    const en = /data-zh="([^"]*)"/.exec(m[2]);
    assert.ok(en, "带 data-fill 的都得有中文：" + m[3].slice(0, 30));
    const zh = tokens(m[3]), e = tokens(unescape(en[1]));
    assert.ok(zh.length > 0, "这一段没有记号，不用 data-fill：" + m[3].slice(0, 30));
    assert.deepEqual([...e].sort(), [...zh].sort(), "中英文的数字对不上：" + m[3].slice(0, 40));
    for (const k of zh) assert.ok(k in D.say, `{${k}} 在 speed-data.js 里没有`);
    seen += zh.length + e.length;
  }
  assert.ok(seen > 40, "记号比预想的少，匹配规则可能漏了");
  assert.equal(tokens(main).length, seen, "有记号写在了没带 data-fill 的地方（不会被换成数字）");
});

test("正文里不手写测出来的数（两位小数的秒数只能来自记号）", () => {
  const prose = main.replace(/<svg[\s\S]*?<\/svg>/g, "").replace(/style="[^"]*"/g, "").replace(/\{[\w.-]+\}/g, "");
  assert.deepEqual(prose.match(/\d\.\d\d/g) || [], []);
});

test("说法和数字对得上：没有一格更慢才能说「0 格」，提到的格数是算出来的", () => {
  // 页面上「慢于对手的格子数」是填进去的；这里守住生成器算它的口径：不留余量，五条路 × 十种文件 × 两种网络 × 三项指标
  assert.equal(Number(D.say.cells), D.paths.length * D.files.length * Object.keys(D.nets).length * 3);
  let behind = 0, least = Infinity;
  for (const net of Object.values(D.cells)) for (const c of Object.values(net)) for (const row of Object.values(c.rows)) for (const p of D.paths) {
    behind += row[p] > row.rival;   // 两位小数上也不能反过来
    if (p !== "app-file") least = Math.min(least, c.gain[p].min);
  }
  if (Number(D.say.behind) === 0) assert.equal(behind, 0, "原始数据说 0 格更慢，取两位小数以后却有格子反过来了");
  assert.equal(D.say["least.server"], least.toFixed(1));
});

test("图和表里用到的名字页面都认得", () => {
  for (const f of D.files) assert.ok(js.includes(`"${f}":`), f);
  for (const p of D.paths) assert.ok(js.includes(`"${p}":`), p);
  for (const net of Object.values(D.cells)) for (const c of Object.values(net)) for (const row of Object.values(c.rows)) assert.ok(js.includes(`"${row.by}":`), row.by);
});

test("带 † 的格式（服务器事先备过的）和服务端的规则一致", () => {
  const server = readFileSync(at("nas-backend/server.mjs"), "utf8");
  const setOf = (name) => new Set([...new RegExp(`const ${name} = new Set\\(\\[([^\\]]*)\\]\\)`).exec(server)[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]));
  const seekable = setOf("RAW_SEEKABLE"), vcodec = setOf("RAW_VCODEC");
  const codec = (f) => ({ h264: "h264", hevc: "hevc", av1: "av1", vp9: "vp9", mpeg4: "mpeg4", mpeg2: "mpeg2video", wmv2: "wmv2" })[f.split(/[-.]/)[0]];
  const want = D.files.filter((f) => !(seekable.has(f.slice(f.lastIndexOf("."))) && vcodec.has(codec(f)))).sort();
  const got = [.../const PREPARED = new Set\(\[([^\]]*)\]\)/.exec(js)[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]).sort();
  assert.deepEqual(got, want);
});
