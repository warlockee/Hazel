// 网页片库：用连接码登录，看整个片库、管自己发出去的分享；管理员在这里处理申请、停掉分享、改设置。
// 地址 /s/library#<服务器指纹>。连接码只存在这个浏览器里，用来和服务器互相验证，不会发给本站。
import { Link, codeId, normCode } from "./share-link.js";
import { Player, ready } from "./share-player.js";
import { $, T, act, box, copy, day, el, left, store, talk, when, why } from "./share-ui.js";

const app = $("app"), lang = T("zh-CN", "en");
let fp = /^#([a-z2-7]{52})/.exec(location.hash)?.[1] || store.get("hz-last") || "";
addEventListener("hashchange", () => location.reload());
document.title = T("家庭片库 · 榛子", "Home library · Hazel");
$("links").prepend(el("a", { href: "https://hazel.direct/" + T("?lang=zh", "") }, T("榛子是什么", "What is Hazel?")));
let link, token, who, player, page = "films", admin = null;
const api = (p, body) => link.json(`/k/${token}${p}`, body);
const say = (x) => app.replaceChildren(el("p", { className: "empty", role: "status" }, x));

/* ── 登录 ── */
function login(note = "") {
  const f = el("input", { required: true, autocomplete: "off", placeholder: "https://get.hazel.direct/join#…" }), c = el("input", { required: !!fp, autocomplete: "off", autocapitalize: "characters", spellcheck: false, placeholder: "XXXX-XXXX-XXXX" });
  const out = el("p", { className: "oops", role: "alert" }, note), b = el("button", { className: "btn" }, T("打开片库", "Open library"));
  app.replaceChildren(el("div", { className: "login" }, el("h1", {}, T("在浏览器里打开家庭片库", "Open a home library in your browser")), el("p", {}, fp ? T("填你的连接码。它只存在这个浏览器里。", "Enter your access code. It stays in this browser.") : T("粘贴主人发给你的邀请链接。", "Paste the invitation link from the library's owner.")),
    el("form", { onsubmit: act(b, out, async () => {
      let code = c.value;
      if (!fp) {
        const q = new URLSearchParams((f.value.split("#")[1] || "")); const got = q.get("f") || "";
        if (!/^[a-z2-7]{52}$/.test(got)) throw Object.assign(new Error(T("这不是完整的邀请链接，或者那台服务器没有开远程访问。", "That isn't a full invitation link, or the server doesn't have remote access on.")), { said: true });
        fp = got; code = q.get("c") || code;
      }
      if (normCode(code).length < 8) throw Object.assign(new Error(T("连接码不完整", "The access code is incomplete")), { said: true });
      b.textContent = T("正在连接…", "Connecting…");
      try { await enter(code); } finally { b.textContent = T("打开片库", "Open library"); }
    }) }, fp ? el("label", {}, T("连接码", "Access code"), c) : el("label", {}, T("邀请链接", "Invitation link"), f), el("div", { className: "row" }, b, fp && el("button", { className: "plain", type: "button", onclick: () => { fp = ""; store.del("hz-last"); history.replaceState(null, "", location.pathname + location.search); login(); } }, T("换一个片库", "Another library"))), out)));
}
async function enter(code) {
  code = normCode(code);
  link = new Link({ fp, id: "c:" + await codeId(code), secret: code, lang }); window.hz = { link };
  const sw = ready(link);
  try { await link.open(); } catch (e) { throw ["denied", "expired"].includes(e.message) ? Object.assign(new Error(T("连接码不对，或者已经失效。", "That access code is wrong or no longer works.")), { said: true, code: true }) : e; }
  link.watch(); await sw;
  token = (await link.json("/api/edge/request", { method: "POST", path: "/api/account/loginByPassword", body: btoa(JSON.stringify({ username: "web", password: code })) })).token;
  store.set("hz-lib-" + fp, code); store.set("hz-last", fp); history.replaceState(null, "", location.pathname + location.search + "#" + fp);
  link.ondead = (e) => { player?.stop(); store.del("hz-lib-" + fp); login(why(e.message === "busy" ? e : { said: true, message: T("这个连接码已经失效。", "This access code no longer works.") })); };
  who = await api("/share/mine"); if (who.admin) admin = await api("/share/admin");
  page = who.admin && admin.requests.some((r) => r.state === "pending") ? "asks" : "films"; frame();
}

/* ── 框架 ── */
function frame() {
  player?.stop(); player = null;
  const waiting = admin?.requests.filter((r) => r.canSay || (r.state === "pending" && !r.left)).length || 0, tab = (k, name, n) => el("button", { type: "button", ariaCurrent: String(page === k), onclick: () => { page = k; frame(); } }, name, n ? el("b", {}, String(n)) : null);
  const main = el("div");
  app.replaceChildren(el("nav", { className: "tabs" }, tab("films", T("片库", "Library")), tab("shares", T("我的分享", "My shares")), who.admin && tab("asks", T("申请", "Requests"), waiting), who.admin && tab("rules", T("分享设置", "Sharing"))), main);
  ({ films, shares, asks, rules })[page](main);
}
const guard = (box, f) => f().catch((e) => box.replaceChildren(el("p", { className: "oops" }, why(e))));

/* ── 片库 ── */
const covers = new Map(), eye = new IntersectionObserver((es) => { for (const e of es) if (e.isIntersecting) { eye.unobserve(e.target); cover(e.target); } }, { rootMargin: "400px" });
async function cover(s) { const id = s.dataset.id; try { if (!covers.has(id)) covers.set(id, link.fetch(`/k/${token}/media/cover/${id}.jpg`).then((r) => (r.status === 200 ? URL.createObjectURL(r.blob) : ""))); const u = await covers.get(id); if (u) s.style.backgroundImage = `url(${u})`; } catch { covers.delete(id); } }
let all = null;
function films(main) {
  const grid = el("div", { className: "grid" }), q = el("input", { type: "search", placeholder: T("找片名", "Find a film"), ariaLabel: T("找片名", "Find a film") }), tail = el("p", { className: "empty" }, all ? "" : T("正在读取片库…", "Loading library…")); let shown = 0, list = [];
  main.append(q, grid, tail);
  const add = () => { for (const v of list.slice(shown, shown += 60)) { const s = el("span"); s.dataset.id = v.id; eye.observe(s); grid.append(el("button", { className: "film", type: "button", onclick: () => watch(v) }, s, el("em", {}, v.title), el("small", {}, v.duration || ""))); } more.hidden = shown >= list.length; };
  const more = el("button", { className: "btn2", type: "button", hidden: true, onclick: add }, T("再看一些", "Show more")); main.append(el("div", { className: "row" }, more));
  const show = () => { const k = q.value.trim().toLowerCase(); list = k ? all.filter((v) => v.title.toLowerCase().includes(k)) : all; shown = 0; grid.replaceChildren(); add(); tail.textContent = list.length ? "" : T("没有找到", "Nothing found"); };
  q.addEventListener("input", () => all && show());
  if (all) return show();
  guard(tail, async () => {
    const get = (n) => link.json(`/k/${token}/api/edge/request`, { method: "GET", path: `/api/videos?size=100&page=${n}` });
    const a = await get(1); all = a.items; show();
    for (let n = 2; n <= a.pagination.pages; n++) all.push(...(await get(n)).items);
    if (a.pagination.pages > 1 && main.isConnected) { if (q.value.trim()) show(); else { list = all; more.hidden = shown >= list.length; } }
  });
}
async function watch(v) {
  const main = app.lastElementChild, screen = el("div", { className: "screen" }), out = el("p", { className: "oops", role: "alert" }), box2 = el("div", { className: "more" });
  scrollTo(0, 0); main.replaceChildren(el("button", { className: "plain", type: "button", onclick: frame }, T("← 返回片库", "← Library")), el("h1", {}, v.title), screen, box2, out);
  player = window.hz.player = new Player(link, screen); player.onfail = (e) => player?.say(why(e));
  shareBox(box2, v); let subs;
  try { await player.play({ id: `${fp.slice(0, 8)}-${v.id}`, keys: () => api(`/share/keys?video=${v.id}`), ask: async (sliced) => { const w = await api(`/share/play?video=${v.id}&hls=${sliced ? 1 : 0}`); subs = w.subs; return w; } }); if (subs) link.json(subs).then((c) => player?.cues(c)).catch(() => {}); } catch (e) { player?.say(why(e)); }
}
function shareBox(main, v) {
  const days = el("select", {}, [1, 7, 30].map((d) => el("option", { value: d, selected: d === 7 }, T(`${d} 天`, d === 1 ? "1 day" : `${d} days`)))), out = el("p", { className: "oops", role: "alert" }), b = el("button", { className: "btn", type: "button" }, T("生成链接", "Create link")), res = el("div");
  b.onclick = act(b, out, async () => { const s = await api(`/share/new?video=${v.id}&days=${days.value}`); res.replaceChildren(linkRow(s.link)); });
  main.append(el("h2", {}, T("分享给朋友", "Share with a friend")), el("p", {}, T("对方在浏览器里就能看，只能看这一部。", "They watch it in their browser, and only this film.")), el("label", {}, T("多久有效", "Works for"), days), el("div", { className: "row" }, b), res, out);
}
function linkRow(url) { const b = el("button", { className: "btn2", type: "button", onclick: () => copy(url, b) }, T("复制链接", "Copy link")); return el("div", {}, el("input", { value: url, readOnly: true, ariaLabel: T("分享链接", "Share link"), onfocus: (e) => e.target.select() }), el("div", { className: "row" }, b, navigator.share && el("button", { className: "plain", type: "button", onclick: () => navigator.share({ url }).catch(() => {}) }, T("发送…", "Send…")))); }

/* ── 我的分享 ── */
const STATE = { pending: T("等主人回复", "waiting for the owner"), approved: T("已通过", "approved"), denied: T("没有通过", "not approved"), expired: T("没人处理，已关闭", "closed without an answer") };
function shareItem(s, redraw) {
  const out = el("p", { className: "oops", role: "alert" }), b = el("button", { className: "plain", type: "button" }, T("停止分享", "Stop sharing"));
  b.onclick = act(b, out, async () => { await api("/share/stop", { id: s.id }); await redraw(); });
  return el("div", { className: "item" }, el("h3", {}, s.title), el("p", { className: "meta" }, [s.by && T(`${s.by} 分享`, `Shared by ${s.by}`), s.live ? T(`还有 ${left(s.expires)}`, `${left(s.expires)} left`) : s.stopped ? T("已停止", "Stopped") : T("已到期", "Expired"), T(`${s.opened} 台设备打开过`, `opened on ${s.opened} device${s.opened === 1 ? "" : "s"}`)].filter(Boolean).join(" · ")),
    ...(s.requests || []).map((r) => el("p", { className: "meta" }, T(`${r.name} 申请看整个片库：${STATE[r.state]}`, `${r.name} asked for the whole library: ${STATE[r.state]}`))),
    s.live && el("div", { className: "row" }, s.link && ((x) => { const c = el("button", { className: "plain", type: "button", onclick: () => copy(s.link, c) }, T("复制链接", "Copy link")); return c; })(), b), out);
}
function shares(main) {
  const redraw = async () => { who = await api("/share/mine"); main.replaceChildren(...(who.shares.length ? who.shares.map((s) => shareItem(s, redraw)) : [el("p", { className: "empty" }, T("还没有分享过。打开一部片，下面就有「分享给朋友」。", "Nothing shared yet. Open a film and look for “Share with a friend” below it."))])); };
  main.append(el("p", { className: "empty" }, "…")); guard(main, redraw);
}

/* ── 申请（管理员） ── */
function asks(main) {
  const draw = (n) => {
    admin = n; const bar = app.querySelector(".tabs"); if (bar) { const w = admin.requests.filter((r) => r.canSay || (r.state === "pending" && !r.left)).length, b = bar.children[2]; b.querySelector("b")?.remove(); if (w) b.append(el("b", {}, String(w))); }
    main.replaceChildren(...(admin.requests.length ? admin.requests.map(one) : [el("p", { className: "empty" }, T("现在没有申请。有人看完你家成员分享的片子、想看更多时，会写给你，出现在这里。", "No requests right now. When someone who watched a shared film wants to see more, their message shows up here."))]));
  };
  const one = (r) => {
    const out = el("p", { className: "oops", role: "alert" }), send = (b, body) => (b.onclick = act(b, out, async () => draw(await api("/share/admin/answer", { id: r.id, ...body() })))), btn = (c, t) => el("button", { className: c, type: "button" }, t);
    const it = el("div", { className: "item" }, el("h3", {}, r.name), el("p", { className: "meta" }, T(`${r.via} 分享的《${r.title}》 · ${when(r.at)}`, `${r.via} shared “${r.title}” · ${when(r.at)}`) + (r.state === "pending" ? "" : ` · ${r.state === "approved" ? (r.until ? T(`已通过，到 ${day(r.until)}`, `approved until ${day(r.until)}`) : T("已通过，长期", "approved, no end date")) : STATE[r.state]}`)), talk(r.msgs, "owner", { guest: r.name }));
    if (r.state !== "pending") return it;
    if (r.canSay) { const { a, n } = box(admin.rules.textMax, { rows: 2, placeholder: T(`问一句（还能说 ${r.left} 次）`, `Ask them something (${r.left} left)`) }), b = btn("btn2", T("回复", "Reply")); send(b, () => ({ action: "say", text: a.value })); it.append(a, n, el("div", { className: "row" }, b)); }
    else it.append(el("p", { className: "meta" }, r.left ? T("等对方回复。你现在也可以直接决定。", "Waiting for their reply. You can also decide now.") : T("三轮对话用完了，请决定。", "All three rounds are used. Please decide.")));
    const d = el("select", { ariaLabel: T("能看多久", "Access for") }, [[7, T("7 天", "7 days")], [30, T("30 天", "30 days")], [0, T("长期", "No end date")]].map(([v, t]) => el("option", { value: v, selected: v === 30 }, t))); d.style.cssText = "width:auto;margin:0";
    const ok = btn("btn", T("同意，可以看", "Approve for")), no = btn("btn2", T("不同意", "Decline")), bl = btn("plain", T("不同意，并且不再收这个人的申请", "Decline and block"));
    send(ok, () => ({ action: "approve", days: Number(d.value) })); send(no, () => ({ action: "deny" })); send(bl, () => ({ action: "block" }));
    it.append(el("div", { className: "row" }, ok, d, no), el("div", { className: "row" }, bl), out, el("p", { className: "meta" }, T("同意以后对方能看整个片库，出现在 App 的「设备管理」里，随时可以撤销。不同意时对方只会看到「没有通过」。", "Approving lets them watch the whole library. They appear under Devices in the app, where you can remove them anytime. If you decline, they only see that it wasn't approved.")));
    return it;
  };
  draw(admin); guard(main, async () => draw(await api("/share/admin")));
}

/* ── 分享设置（管理员） ── */
function rules(main) {
  const redraw = (n) => {
    admin = n; const s = admin.settings, out = el("p", { className: "oops", role: "alert" }), chk = (v) => el("input", { type: "checkbox", checked: v }), on = chk(s.on), rq = chk(s.requests), bw = el("input", { type: "number", min: 0, max: 1000, value: s.guest_mbps }), name = el("input", { value: s.name, maxLength: 30, placeholder: T("例如：小明家", "For example: The Lees") }), b = el("button", { className: "btn" }, T("保存", "Save"));
    main.replaceChildren(el("form", { className: "login", onsubmit: act(b, out, async () => { redraw(await api("/share/admin/set", { on: on.checked, requests: rq.checked, guest_mbps: Number(bw.value) || 0, name: name.value })); }) },
      el("label", { className: "check" }, on, T("成员可以分享单部影片", "Members can share single films")), el("label", { className: "check" }, rq, T("接受访问申请", "Accept access requests")),
      el("label", {}, T("访客一共最多用多少上行带宽（Mbps，0 = 不限）", "Upload limit for all guests together (Mbps, 0 = no limit)"), bw), el("label", {}, T("片库叫什么（可不填）", "Library name (optional)"), name), el("div", { className: "row" }, b), out),
      el("h2", { style: "margin-top:34px" }, T("所有分享", "All shares")), ...(admin.shares.length ? admin.shares.map((x) => shareItem(x, async () => redraw(await api("/share/admin")))) : [el("p", { className: "empty" }, T("现在没有分享。", "Nothing is shared right now."))]));
    if (admin.blocked) { const u = el("button", { className: "plain", type: "button" }, T(`解除屏蔽的 ${admin.blocked} 个人`, `Unblock ${admin.blocked}`)), o = el("p", { className: "oops" }); u.onclick = act(u, o, async () => redraw(await api("/share/admin/unblock", {}))); main.append(el("div", { className: "row" }, u), o); }
  };
  redraw(admin);
}
setInterval(async () => { if (who?.admin && !document.hidden && !link.busy && page === "asks" && !app.querySelector("textarea:focus") && ![...app.querySelectorAll("textarea")].some((a) => a.value)) try { const n = await api("/share/admin"); if (JSON.stringify(n.requests) !== JSON.stringify(admin.requests) && page === "asks") { admin = n; frame(); } } catch {} }, 20000);

const kept = fp && store.get("hz-lib-" + fp);
if (kept) { say(T("正在连接…", "Connecting…")); enter(kept).catch((e) => { if (e.code) { store.del("hz-lib-" + fp); return login(why(e)); } say(why(e)); app.append(el("div", { className: "row" }, el("button", { className: "btn2", type: "button", onclick: () => location.reload() }, T("再试一次", "Try again")), el("button", { className: "plain", type: "button", onclick: () => { store.del("hz-lib-" + fp); login(); } }, T("换个连接码", "Use another code")))); }); } else login();
