// 服务器下载页：按 /server.json（scripts/server/release.sh 维护）填下载按钮
import { t } from "./lang.js";

const $ = (id) => document.getElementById(id);
const mb = (n) => `${Math.round(n / 1048576)} MB`;
const fill = (key, id) => {
  const f = files[key], btn = $(id + "-btn"), meta = $(id + "-meta");
  if (!f) { if (btn) btn.textContent = t("还没有发布", "Not available yet"); return; }
  if (btn) { btn.href = "/" + f.url; btn.removeAttribute("aria-disabled"); }
  meta.innerHTML = `<span>${t("版本", "Version")} <b>${f.version}</b></span><span>${mb(f.size)}</span>`;
};
let files = {};
try {
  const r = await (await fetch("/server.json", { cache: "no-store" })).json();
  files = r.files || {};
  $("foot-ver").textContent = Object.values(files).map((f) => f.version).sort().pop() || "";
} catch {}
fill("win-x64", "win");
fill("macos", "mac");
fill("linux-x64", "linux");
$("copy").addEventListener("click", async () => {
  try { await navigator.clipboard.writeText($("cmd").textContent.trim()); $("copy").textContent = t("已复制", "Copied"); } catch {}
});
