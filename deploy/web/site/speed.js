// 「速度」页。正文里的 {记号}、图和表里的数字都来自 speed-data.js（scripts/bench/speedpage.py 从原始测速结果生成），
// 这里只管排版：哪种网络、哪项指标由上面那一行按钮选，图和表一起换。地址后面加 ?net=far&m=seek 可以直接打开某一格。
import { t } from "./lang.js";
import D from "./speed-data.js";

const $ = (id) => document.getElementById(id);
const h = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
const s2 = (v) => v.toFixed(2);

// 正文：{wan.first.app} 这样的记号换成数字（排好版的字都在 D.say 里）
for (const e of document.querySelectorAll("[data-fill]")) e.innerHTML = e.innerHTML.replace(/\{([\w.-]+)\}/g, (m, k) => D.say[k] ?? m);

const NET = {
  wan: [t("外网", "Internet"), t(`往返 ${D.nets.wan.rtt}ms · ${D.nets.wan.mbit}Mbit`, `${D.nets.wan.rtt} ms · ${D.nets.wan.mbit} Mbit/s`)],
  far: [t("跨洋", "Across an ocean"), t(`往返 ${D.nets.far.rtt}ms · ${D.nets.far.mbit}Mbit`, `${D.nets.far.rtt} ms · ${D.nets.far.mbit} Mbit/s`)],
};
const KEY = {
  first: [t("首帧", "First frame"), t("下命令打开，到第一帧画面出来", "from “open” to the first picture")],
  seek: [t("拖动", "Seek"), t("跳到新位置，到那里的画面出来", "from the jump to the picture at the new position")],
  resume: [t("续播", "Resume"), t("下命令打开，到上次看到的位置出画面", "from “open” to the picture where you stopped")],
};
const FILES = {
  "h264-faststart.mp4": ["H.264 · MP4", t("索引在前", "index at the start")],
  "h264-moov-end.mp4": ["H.264 · MP4", t("索引在末尾", "index at the end")],
  "h264-mkv.mkv": ["H.264 · MKV", ""],
  "hevc.mkv": ["HEVC · MKV", ""],
  "av1.mp4": ["AV1 · MP4", ""],
  "vp9.webm": ["VP9 · WebM", ""],
  "h264-ts.ts": ["H.264 · TS", ""],
  "mpeg4.avi": ["MPEG-4 · AVI", ""],
  "mpeg2.mpg": ["MPEG-2 · MPG", ""],
  "wmv2.wmv": ["WMV", ""],
};
// 榛子服务端事先备过的格式（nas-backend/server.mjs 的 canRaw 不放行的那些）：「配榛子服务端」播的是备好的那一份
const PREPARED = new Set(["av1.mp4", "vp9.webm", "h264-ts.ts", "mpeg4.avi", "mpeg2.mpg", "wmv2.wmv"]);
const WHO = {
  "vlc-file": "VLC", "vlc-fast-file": t("VLC，快速跳转", "VLC, fast seek"),
  "vlc-c300-file": t("VLC，快速跳转，缓冲 300ms", "VLC, fast seek, 300 ms cache"),
  "vlc-c100-file": t("VLC，快速跳转，缓冲 100ms", "VLC, fast seek, 100 ms cache"),
  "mpv-file": "mpv", "mpv-fast-file": t("mpv，跳到关键帧", "mpv, keyframe seek"),
  "mpv-lowlat-file": t("mpv，低延迟配置", "mpv, low-latency profile"),
  "hazel-file": t("mpv，照 Hazel 的设置", "mpv, Hazel’s settings"),
  "jf-direct": "Jellyfin",
};
const SERIES = [
  ["r", "rival", t("最快的对手", "Fastest rival")],
  ["a", "app-file", t("榛子 · 视频直链", "Hazel · Direct link")],
  ["h", "app", t("榛子 + 榛子服务端", "Hazel + Hazel Server")],
];
const PATHS = {
  "app-file": t("榛子 · 视频直链", "Hazel · Direct link"),
  "app": t("配榛子服务端", "With Hazel Server"),
  "app-pre": t("同左，已提前取", "Same, prefetched"),
  "app-tun": t("远程直连", "Remote access"),
  "app-pre-tun": t("远程直连，已提前取", "Remote access, prefetched"),
};
const unit = t(" 秒", " s");
const nameOf = (f) => FILES[f][0] + (PREPARED.has(f) ? " †" : "");

const q = new URLSearchParams(location.search);
let net = q.get("net") in NET ? q.get("net") : "wan";
let key = q.get("m") in KEY ? q.get("m") : "first";

function seg(box, items, pick) {
  for (const [id, label, small] of items) {
    const b = h("button", "", label);
    b.type = "button";
    b.dataset.id = id;
    if (small) b.append(h("small", "", small));
    b.onclick = () => { pick(id); draw(); };
    box.append(b);
  }
}
const press = (box, id) => { for (const b of box.children) b.setAttribute("aria-pressed", String(b.dataset.id === id)); };

function draw() {
  press($("f-net"), net);
  press($("f-key"), key);
  const c = D.cells[net][key];
  $("what").textContent = t(`${NET[net][0]}（${NET[net][1]}）· ${KEY[key][0]}：${KEY[key][1]}`, `${NET[net][0]} (${NET[net][1]}) · ${KEY[key][0]}: ${KEY[key][1]}`);

  // 图：三条横条共用一把尺，最长的那条顶到头
  const plot = $("plot");
  plot.replaceChildren();
  const max = Math.max(...D.files.flatMap((f) => SERIES.map(([, m]) => c.rows[f][m])));
  const grid = h("div", "grid");
  const step = [0.1, 0.2, 0.25, 0.5, 1, 2, 2.5, 5, 10].find((x) => max / x <= 5) ?? 10;
  for (let i = 0; i * step <= max + 1e-9; i++) {
    const v = +(i * step).toFixed(2), x = `${(v / max) * 100}%`;
    const line = h("i"), lab = h("span", "", String(v));
    line.style.left = lab.style.left = x;
    grid.append(line, lab);
  }
  grid.lastChild.textContent += unit;
  plot.append(grid);
  for (const f of D.files) {
    const row = c.rows[f], note = FILES[f][1];
    const g = h("div", "grp"), gl = h("div", "gl", nameOf(f)), bars = h("div", "bars"), tip = h("div", "tip");
    g.tabIndex = 0;
    g.setAttribute("role", "listitem");
    if (note) gl.append(h("small", "", note));
    tip.append(h("b", "", nameOf(f) + (note ? t(`（${note}）`, ` (${note})`) : "")));
    const said = [];
    for (const [cls, m, label] of SERIES) {
      const bar = h("div", "bar " + cls), fill = h("i");
      fill.style.width = `${(row[m] / max) * 100}%`;
      bar.append(fill, h("span", "", s2(row[m])));
      bars.append(bar);
      const who = label + (m === "rival" ? t(`：${WHO[row.by]}`, `: ${WHO[row.by]}`) : "");
      const line = h("div", cls), left = h("span");
      left.append(h("i"), who);
      line.append(left, h("span", "", s2(row[m]) + unit));
      tip.append(line);
      said.push(`${who} ${s2(row[m])}${unit}`);
    }
    g.setAttribute("aria-label", `${nameOf(f)}${note ? " " + note : ""}: ${said.join(t("；", "; "))}`);
    g.append(gl, bars, tip);
    plot.append(g);
  }

  // 表：五种用法都在，最后一行是十种文件的中位数
  const table = $("table");
  table.replaceChildren();
  const head = h("tr");
  for (const x of [t("格式", "Format"), t("对手里最快的", "Fastest rival"), ...Object.values(PATHS)]) head.append(h("th", "", x));
  const thead = h("thead"), body = h("tbody");
  thead.append(head);
  for (const f of D.files) {
    const row = c.rows[f], tr = h("tr"), name = h("td", "", nameOf(f)), rival = h("td", "", s2(row.rival));
    if (FILES[f][1]) name.append(h("small", "", FILES[f][1]));
    rival.append(h("small", "", WHO[row.by]));
    tr.append(name, rival, ...Object.keys(PATHS).map((p) => h("td", "", s2(row[p]))));
    body.append(tr);
  }
  const mid = h("tr", "m");
  mid.append(h("td", "", t("中位数", "Median")), h("td", "", s2(c.mid.rival)), ...Object.keys(PATHS).map((p) => h("td", "", s2(c.mid[p]))));
  body.append(mid);
  table.append(thead, body);
}

// 先列直链，再列服务端与对照组。按十种文件的中位数回放。
let rnet = "wan";
function race() {
  press($("r-net"), rnet);
  const lanes = $("lanes");
  lanes.replaceChildren();
  const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const rows = [];
  for (const [k, label] of [["first", t("点开一部片", "Starting a film")], ["seek", t("拖动进度条", "Seeking")], ["resume", t("接着上次看", "Resuming")]]) {
    const mid = D.cells[rnet][k].mid;
    lanes.append(h("div", "what", label));
    lanes.lastChild.style.margin = "16px 0 -8px";
    for (const [cls, who, v] of [
      ["direct", t("榛子 · 视频直链", "Hazel · Direct link"), mid["app-file"]],
      ["hz", t("榛子 + 榛子服务端", "Hazel + Hazel Server"), mid.app],
      ["", t("最快的对手", "Fastest rival"), mid.rival]
    ]) {
      const lane = h("div", "lane " + cls), nm = h("div", "nm"), track = h("div", "track"), fill = h("i");
      nm.append(h("span", "", who), h("b", "", s2(v) + unit));
      track.append(fill);
      lane.append(nm, track);
      lanes.append(lane);
      rows.push([lane, fill, v, Math.max(mid["app-file"], mid.app, mid.rival)]);
    }
  }
  requestAnimationFrame(() => requestAnimationFrame(() => {
    // 同一把尺：每一项里慢的那条走满，快的按秒数停在半路——条越短，等得越少
    for (const [lane, fill, v, max] of rows) {
      fill.style.transition = still ? "none" : `width ${v}s linear`;
      fill.style.width = `${(v / max) * 100}%`;
      setTimeout(() => lane.classList.add("done"), still ? 0 : v * 1000);
    }
  }));
}
seg($("r-net"), Object.entries(NET).map(([id, [a, b]]) => [id, a, b]), (id) => { rnet = id; race(); });
$("again").onclick = race;
race();

seg($("f-net"), Object.entries(NET).map(([id, [a, b]]) => [id, a, b]), (id) => { net = id; });
seg($("f-key"), Object.entries(KEY).map(([id, [a]]) => [id, a]), (id) => { key = id; });
draw();
