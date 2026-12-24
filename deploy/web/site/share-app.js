// 分享页画面下面那一条：劝人用 Hazel 播放器。平时安静，真的卡过才醒目一次。
import { H, T, el } from "./share-ui.js";

/** iPhone 版上架后把 App Store 的地址写在这里，iPhone / iPad 就跟别的设备一样有「下载」；空着就只问「已经装了？」 */
const STORE = "";
/** 关着：国内网络会掐断 App 的直连（2026-12-24 实测 28 次连上 4 次），修好再打开 */
const LIVE = false;
const PAGE = "https://get.hazel.direct/" + T("?lang=zh", "");

/** 什么设备；chat：聊天软件自带的浏览器，唤不起 App 也下不了安装包（安卓的 WebView 还会整页跳成错误页） */
export function device({ userAgent: ua = "", platform = "", maxTouchPoints: touch = 0 } = navigator) {
  const os = /Android/i.test(ua) ? "android" : /iPhone|iPad|iPod/i.test(ua) || (platform === "MacIntel" && touch > 1) ? "ios" : /Windows NT/.test(ua) ? "win" : /Macintosh/.test(ua) ? "mac" : "";
  return { os, chat: /MicroMessenger|\bQQ\/|Weibo|DingTalk|AlipayClient|; wv\)/i.test(ua) };
}

export class App {
  /** code：地址里 # 后面那 26 个字符；tg()：一起看（可能还没有） */
  constructor({ link, player, code, box, tg }) {
    const { os, chat } = device(), get = os === "ios" ? STORE : PAGE; if (!LIVE || !os || location.pathname === "/s/web") return; // /s/web 是 App 自己打开的（一起看），不用再劝
    Object.assign(this, { link, player, code, box, tg, get });
    const line = el("b", {}, H("播放是不是很慢？下载 Hazel 播放器吧。", "Playing slowly? Get the Hazel player.")), have = T("已经装了 Hazel？", "Already have Hazel?");
    this.more = el("span"); this.said = el("p", { role: "status" });
    if (chat) {
      const out = /MicroMessenger|\bQQ\/|Weibo/i.test(navigator.userAgent) ? T("先点右上角 ···，选「在浏览器打开」", "First tap ··· at the top right and choose Open in Browser") : T("先用手机的浏览器打开这个页面", "First open this page in your phone's browser");
      this.more.textContent = get ? T(`${out}，再下载。`, `${out}, then download it.`) : T(`${have}${out}。`, `${have} ${out}.`);
      box.replaceChildren(el("div", {}, get && line, this.more));
    } else {
      const open = el("button", { className: "plain", type: "button", onclick: () => this.open() }, get ? T("用 Hazel 打开", "Open in Hazel") : T("用它打开", "Open it there"));
      this.down = get && el("a", { className: "plain", href: get, target: "_blank", rel: "noopener", onclick: () => this.quiet?.() }, T("下载", "Download")); // 另开一页：片子接着放，装好了也回得来
      this.more.textContent = get ? T("同一条链接，App 里也能放。", "The same link plays in the app too.") : have;
      box.replaceChildren(el("div", {}, get && line, this.more), el("div", { className: "acts" }, open, this.down), this.said);
    }
    box.hidden = false; if (get) this.watch();
  }
  hide() { clearInterval(this.timer); this.quiet?.(); if (this.box) this.box.hidden = true; }
  /** 唤起 App。浏览器不说成没成：页面失去焦点或被盖住就是打开了；一秒半还在原地，多半没装 */
  open() {
    this.quiet?.(); this.said.textContent = "";
    const had = document.hasFocus(), went = () => { this.quiet(); this.said.textContent = ""; this.rest(); }, hid = () => document.hidden && went();
    const t = setTimeout(() => {
      if (document.hidden || (had && !document.hasFocus())) return went();
      removeEventListener("blur", went); // 手机上可能还停在「要打开吗」那个框，答应了页面才被盖住：再等一会儿，只认盖住
      this.said.textContent = this.get ? T("没打开？可能还没装。装好以后回到这里，再点一次「用 Hazel 打开」，就直接放这部片。", "Didn't open? You may not have it yet. Once it's installed, come back here and press Open in Hazel again. It plays this film directly.")
        : T("没打开？可能还没装，在这里接着看就好。", "Didn't open? You may not have it. You can keep watching here.");
      if (this.down) this.down.className = "btn";
    }, 1500), end = setTimeout(() => this.quiet(), 12000);
    this.quiet = () => { clearTimeout(t); clearTimeout(end); removeEventListener("blur", went); document.removeEventListener("visibilitychange", hid); this.quiet = null; };
    addEventListener("blur", went); document.addEventListener("visibilitychange", hid);
    location.href = `hazel://play#${this.code}`; // 没装的话浏览器自己不理，页面不动。用 iframe 得给 CSP 开口子，不用
  }
  /** App 接过去了，这边停下。正一起看着的先退出，不然就成了叫大家都暂停 */
  rest() {
    const v = this.player.v, tg = this.tg(); if (tg?.on) tg.quit();
    if (!this.player.shown) v.addEventListener("playing", () => v.pause(), { once: true });
    v.pause();
  }
  /** 盯着卡没卡：五分钟里停住两回、每回超过一秒半，或者断线重连时画面停了。拖动、切走、换放法引起的等待不算 */
  watch() {
    const { player, link } = this, v = player.v; let hits = [], from = 0, skip, jump = -1e9, cut = -1e9, redos = link.redos;
    this.timer = setInterval(() => {
      const t = performance.now(), tg = this.tg();
      if (v.seeking || document.hidden) jump = t;
      if (link.busy || link.redos !== redos) { redos = link.redos; cut = t; }
      const bad = player.shown && !v.ended && !v.seeking && !document.hidden && ((tg?.on && tg.stalled) || (!v.paused && v.readyState < 3)); // 一起看时卡住的那个会被叫停，看 stalled
      if (!bad) return void (from = 0);
      if (!from) { from = t; skip = t - Math.max(jump, player.mine || -1e9) < 3000; }
      if (skip) return;
      if (from > 0 && t - from > 1500) { from = Infinity; hits = [...hits.filter((x) => t - x < 300000), t]; }
      if (hits.length > 1 || t - cut < 3000) { clearInterval(this.timer); this.loud(); }
    }, 250);
  }
  loud() {
    this.box.classList.add("loud"); if (!this.down) return;
    this.down.className = "btn"; this.more.textContent = T("刚才卡住了。同一条链接，App 里也能放。", "It just stalled. The same link plays in the app too.");
  }
}
