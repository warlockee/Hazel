// 分享页、网页片库共用的小东西。这两页是别人点链接直接打开的，跟浏览器的语言走（?lang= 可以指定）
const root = document.documentElement;
export const zh = /^zh/i.test(new URLSearchParams(location.search).get("lang") || navigator.language || "en");
export const T = (a, b) => (zh ? a : b);
/** 大标题：和 T 一样，另外 deploy/web/fonts.py 靠它收集标题用到的字 */
export const H = T;
root.lang = T("zh-CN", "en");
export const $ = (i) => document.getElementById(i);
/** 建元素；文字一律按文字放，别人写的话里有网址也不会变成链接 */
export function el(tag, props = {}, ...kids) { const e = document.createElement(tag); for (const [k, v] of Object.entries(props)) if (k in e) e[k] = v; else e.setAttribute(k, v); e.append(...kids.flat().filter((x) => x !== null && x !== undefined && x !== false)); return e; }
export const store = { get(k) { try { return localStorage.getItem(k); } catch { return null; } }, set(k, v) { try { localStorage.setItem(k, v); } catch {} }, del(k) { try { localStorage.removeItem(k); } catch {} } };
export const day = (t) => new Date(t).toLocaleDateString(T("zh-CN", "en"), { month: "short", day: "numeric" });
export const when = (t) => new Date(t).toLocaleString(T("zh-CN", "en"), { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
export function left(t) { const h = (t - Date.now()) / 3600e3, d = Math.ceil(h / 24); return h < 1 ? T("不到 1 小时", "less than an hour") : h < 23 ? T(`${Math.ceil(h)} 小时`, `${Math.ceil(h)} hours`) : T(`${d} 天`, d === 1 ? "1 day" : `${d} days`); }
const WHY = {
  nonet: ["现在没有网络。连上网再试。", "You're offline. Connect and try again."],
  signal: ["连不上牵线服务。检查一下网络，再试一次。", "Can't reach the connection service. Check your network and try again."],
  offline: ["对方家里的服务器现在不在线，晚点再试。", "Their server is offline right now. Try again later."],
  old: ["对方的服务器版本太旧，还不能在浏览器里看。请对方更新服务器。", "Their server is too old for watching in a browser. Ask them to update it."],
  expired: ["这个分享已经到期，或者被停掉了。请对方再发一次。", "This share has expired or was stopped. Ask for a new link."],
  denied: ["链接不完整，或者已经失效。请对方重新复制一次完整的链接。", "This link is incomplete or no longer valid. Ask for the full link again."],
  busy: ["这条链接现在看的人满了，等一位看完再来。", "Too many people are watching with this link. Try again when someone leaves."],
  slow: ["试得太频繁了，过一分钟再来。", "Too many tries. Wait a minute."],
  unreachable: ["这个网络连不过去。换成手机流量或另一个 Wi‑Fi 再试。", "This network can't get through. Try mobile data or another Wi‑Fi."],
  browser: ["这个浏览器太旧，放不了。更新系统，或者把链接复制到 Chrome、Safari 里打开。", "This browser is too old to play it. Update it, or open the link in Chrome or Safari."],
  lost: ["网络断了一下，请再试一次。", "The connection dropped. Try again."],
};
export const why = (e) => (e.said ? e.message : T(...(WHY[e.message] || ["出错了，请刷新再试。", "Something went wrong. Refresh and try again."])));
/** 按钮点了以后变灰，直到做完；出错写到 out 里 */
export const act = (b, out, f) => async (ev) => { ev?.preventDefault(); if (b.disabled) return; b.disabled = true; out.textContent = ""; try { await f(); } catch (e) { out.textContent = why(e); } finally { b.disabled = false; } };
export async function copy(text, b) { try { await navigator.clipboard.writeText(text); } catch { const t = el("textarea", { value: text }); document.body.append(t); t.select(); document.execCommand("copy"); t.remove(); } const o = b.textContent; b.textContent = T("已复制", "Copied"); setTimeout(() => (b.textContent = o), 1500); }
/** 对话：谁说的、什么时候 */
export const talk = (msgs, me, names) => el("ol", { className: "talk" }, msgs.map((m) => el("li", { className: m.from === me ? "me" : "" }, el("b", {}, m.from === me ? T("我", "You") : names[m.from]), el("p", {}, m.t), el("small", {}, when(m.at)))));
/** 多行输入框带字数 */
export function box(max, props = {}) {
  const n = el("small", { className: "count" }, `0 / ${max}`), a = el("textarea", { rows: 3, ...props });
  a.addEventListener("input", () => { const c = [...a.value].length; n.textContent = `${c} / ${max}`; n.classList.toggle("over", c > max); });
  return { a, n };
}
/** 一页的开头：标题、一句话，配一幅画（白天、夜里各一版） */
export const scene = (art, title, text) => el("header", { className: "scene" }, el("div", {}, el("h1", {}, title), el("p", {}, text)), painting(art));
export const painting = (art) => el("div", { className: `art ${art}`, ariaHidden: "true" }, el("i", { className: "day" }), el("i", { className: "night" }));
/** 几选一的按钮；取 .value */
export function seg(options, value) {
  const box = el("div", { className: "seg", role: "group" }); box.value = value;
  box.append(...options.map(([v, t]) => el("button", { type: "button", ariaPressed: String(v === value), onclick: (e) => { box.value = v; for (const b of box.children) b.ariaPressed = String(b === e.target); } }, t)));
  return box;
}
