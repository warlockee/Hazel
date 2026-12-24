// 分享页：打开就放那一部片；看完了想看更多，写明理由找主人要。
// 地址 hazel.direct/s/#<服务器指纹前 10 位><分享编号 4><密钥 12>：# 后面的内容浏览器不会发给本站。
import { Link } from "./share-link.js";
import { Player, ready } from "./share-player.js";
import { Together } from "./share-together.js";
import { App } from "./share-app.js";
import { $, H, T, act, box, copy, el, left, painting, store, talk, when, why } from "./share-ui.js";

if (location.pathname === "/s") location.replace("/s/" + location.search + location.hash);
const [, fp, id, secret] = /^#([a-z2-7]{10})([0-9A-Za-z]{4})([0-9A-Za-z]{12})$/.exec(location.hash) || [];
addEventListener("hashchange", () => location.reload());
const more = $("more"), words = el("div"); more.hidden = true; more.classList.add("ask"); more.append(words, painting("tree"));
let me = store.get("hz-me"); if (!/^[0-9a-f]{32}$/.test(me || "")) { me = Array.from(crypto.getRandomValues(new Uint8Array(16)), (x) => x.toString(16).padStart(2, "0")).join(""); store.set("hz-me", me); }
const base = `/k/s-${id}-${secret}`, api = (p, body) => link.json(`${base}/share/guest/${p}${p.includes("?") ? "&" : "?"}g=${me}`, body);
const link = new Link({ fp, id: "s:" + id, secret, lang: T("zh-CN", "en"), together: true }), player = new Player(link, $("screen"));
window.hz = { link, player };
let tg, app;
let info, asking = false;

const stop = (e) => { player.say(why(e)); if (e.message !== "browser") app?.hide(); if (!["expired", "denied", "browser", "old"].includes(e.message) && !e.said) $("by").replaceChildren(el("button", { className: "plain", type: "button", onclick: () => location.reload() }, T("再试一次", "Try again"))); };
link.ondead = (e) => { player.stop(); stop(e); };
player.onfail = stop;

function head() {
  $("title").textContent = info.title || T("分享给你的一部片", "A film shared with you"); document.title = `${info.title || "Hazel"} · Hazel`;
  $("by").textContent = info.state === "ok" ? [T(`${info.by} 分享给你`, `Shared by ${info.by}`), info.library, T(`还能看 ${left(info.expires)}`, `available for ${left(info.expires)}`)].filter(Boolean).join(" · ") : "";
}
function finePrint() { $("fine").textContent = T("视频从对方家里的服务器直接传到你这里，不经过本站，也不保存在本站。", "The video comes straight from their home server to you. It never passes through or stays on this site."); }

/* ── 想看更多：申请、对话、结果 ── */
function wants(open = asking) {
  const r = info.request; asking = open; more.hidden = false;
  if (!r || (r.state !== "pending" && r.state !== "approved" && open)) return info.ask ? form(open, r) : r ? result(r) : void (more.hidden = true);
  if (r.state === "approved") return approved(r);
  if (r.state !== "pending") return result(r);
  const out = el("p", { className: "oops", role: "alert" }), kids = [el("h2", {}, r.canSay ? H("主人回复你了", "The owner replied") : H("申请已送到主人那里", "Your request is with the owner")), talk(r.msgs, "guest", { owner: T("主人", "Owner") })];
  if (r.canSay) {
    const { a, n } = box(info.rules.textMax, { required: true, ariaLabel: T("回复", "Reply") }), b = el("button", { className: "btn" }, T("回复", "Reply"));
    kids.push(el("form", { onsubmit: act(b, out, async () => { info = await api("reply", { text: a.value }); wants(); }) }, a, n, el("div", { className: "row" }, b), out));
  } else kids.push(el("p", {}, T("主人回复以后才能再说话。过些时候用这个浏览器再打开这条链接，就能看到结果；急的话请分享给你的人提醒主人一声。", "You can write again after the owner replies. Open this link later in this same browser to see the answer. In a hurry? Ask the person who sent you the link to give them a nudge.")));
  words.replaceChildren(...kids);
}
function form(open, last) {
  if (!open) {
    return words.replaceChildren(el("h2", {}, H("还想看对方的其他片子吗？", "Want to see more of their films?")), el("p", {}, last ? RESULT[last.state]?.() : T("这条链接只能看这一部。想看别的，写几句话找片库的主人要访问权限。", "This link opens just this one. To see the rest, write to the library's owner and ask for access.")),
      el("div", { className: "row" }, el("button", { className: "btn", type: "button", onclick: () => { wants(true); more.querySelector("input")?.focus(); } }, T("向主人申请", "Ask the owner"))));
  }
  const name = el("input", { maxLength: 40, required: true, autocomplete: "name", value: last?.name || store.get("hz-name") || "" }), { a, n } = box(info.rules.textMax, { required: true, placeholder: T("例如：我是小红，小明的同事。想看看你收藏的纪录片。", "For example: I'm Ana, I work with Sam. I'd love to see your documentaries.") });
  const out = el("p", { className: "oops", role: "alert" }), b = el("button", { className: "btn" }, T("发给主人", "Send to the owner"));
  words.replaceChildren(el("h2", {}, H("向主人申请访问", "Ask the owner for access")),
    el("form", { onsubmit: act(b, out, async () => { info = await api("apply", { name: name.value, reason: a.value }); store.set("hz-name", name.value); asking = false; wants(); }) },
      el("label", {}, T("你的名字", "Your name"), name), el("label", {}, T(`想和主人说的话（必填，至少 ${info.rules.reasonMin} 个字）`, `Message to the owner (required, at least ${info.rules.reasonMin} characters)`), a), n,
      el("div", { className: "row" }, b, el("button", { className: "plain", type: "button", onclick: () => wants(false) }, T("算了", "Cancel"))), out,
      el("p", { className: "fineprint" }, T("主人能看到你写的名字和这些话，还有这条链接是谁分享的。内容只存在主人的服务器上，结束 30 天后删除。", "The owner sees your name, your message and who shared this link. It's kept only on their server and deleted 30 days after the request is closed."))));
}
const RESULT = { denied: () => T("主人这次没有通过你的申请。", "The owner didn't approve your request this time."), expired: () => T("上次的申请一直没有回音，已经关闭了。可以再申请一次。", "Your last request went unanswered and was closed. You can ask again.") };
function result(r) { words.replaceChildren(el("h2", {}, H("申请的结果", "Your request")), el("p", {}, RESULT[r.state]?.() || "")); if (r.state === "expired" && info.ask) form(false, r); }
function approved(r) {
  if (!r.code) return;
  const code = r.code.replace(/(.{4})(?=.)/g, "$1-"), key = el("p", { className: "key" }, code);
  store.set("hz-lib-" + fp, r.code);
  words.replaceChildren(el("h2", {}, H("主人同意了", "You're in")), el("p", {}, r.until ? T(`整个片库都可以看，到 ${when(r.until)} 为止。`, `You can watch the whole library until ${when(r.until)}.`) : T("整个片库都可以看了。", "You can now watch the whole library.")),
    el("div", { className: "row" }, el("a", { className: "btn", href: `/s/library${location.search}#${fp}` }, T("在网页里看", "Watch in the browser")), el("a", { className: "btn2", href: r.join }, T("用榛子 App 看", "Use the Hazel app"))),
    el("p", { style: "margin-top:22px" }, T("你的连接码，换设备时用。别转发给别人：", "Your access code, for other devices. Keep it to yourself:")), key, el("div", { className: "row" }, el("button", { className: "plain", type: "button", onclick: (e) => copy(code, e.target) }, T("复制连接码", "Copy code"))));
}
async function refresh() { if (document.hidden || link.busy || info?.request?.state !== "pending" || more.contains(document.activeElement)) return; try { info = await api("open"); wants(); } catch {} }

(async () => {
  if (!fp) { $("title").textContent = T("链接不完整", "This link is incomplete"); return player.say(why({ message: "denied" })); }
  player.say(T("正在连接…", "Connecting…"));
  const sw = ready(link);
  try {
    await link.start(() => player.say(T("网络不太稳，正在再试…", "The network is shaky. Trying again…"))); link.watch();
    const first = api("open"), playing = player.play({ id, keys: () => api("keys"), ask: async (sliced) => {
      const w = api(`play?hls=${sliced ? 1 : 0}`); w.catch(() => {}); // 两件事一起问，省一个来回
      const o = await first; if (o.state !== "ok") return new Promise(() => {});
      player.at ||= o.from; return w;
    } });
    playing.catch((e) => info?.state === "ok" && stop(e));
    info = await first; head(); finePrint(); wants(false);
    if (info.state === "ok") { tg = window.hz.tg = new Together(link, player, $("together"), $("screen")); app = window.hz.app = new App({ link, player, code: fp + id + secret, box: $("getapp"), tg: () => tg }); }
    if (info.state !== "ok") { player.stop(); player.say({ full: T(`这条链接已经在 8 台设备上打开过了。请 ${info.by} 再发一条给你。`, `This link has already been opened on 8 devices. Ask ${info.by} for a new one.`), gone: T("这部片已经不在对方的片库里了。", "This film is no longer in their library."), expired: why({ message: "expired" }) }[info.state]); }
    else if (info.subs) link.json(info.subs).then((c) => player.cues(c)).catch(() => {});
    if (info.request?.state === "pending" || info.request?.state === "approved") wants();
    setInterval(refresh, 20000); document.addEventListener("visibilitychange", () => setTimeout(refresh, 1500));
  } catch (e) { $("title").textContent ||= T("分享给你的一部片", "A film shared with you"); stop(e); }
  await sw;
})();
player.onended = () => { if (!info.request && info.ask) { wants(false); more.scrollIntoView({ behavior: "smooth", block: "center" }); } };
$("links").prepend(el("a", { href: "https://hazel.direct/" + T("?lang=zh", "") }, T("榛子是什么", "What is Hazel?")));
