// 分享一部片给好友，以及「想看更多」的申请。
//
//   - 每个成员都能分享；拿到链接的人（访客）只能看那一部，不能再往下分享。
//   - 访客想看别的：写明理由申请（必填），主人（管理员）最多和他来回三轮，然后批准或拒绝。
//     防骚扰的关键是「主人不回，申请人就不能再发」，外加每条链接、整个片库的待处理上限。
//   - 批准 = 给他建一个连接码（可以限期），和 App 里邀请设备是同一套，随时能撤销。
//
// 数据在 DATA_DIR/shares.json（只在这台服务器上）。浏览器怎么连进来见 net/cmd/hazel-net/web：
// 它只认 net/web.json 里列着的分享编号和密钥，那个文件由这里写。
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { addDevice, idOf } from "./codes-lib.mjs";

const DAY = 86400e3;
export const RULES = {
  days: [1, 7, 30],          // 分享多久有效
  keyDays: [7, 30, 0],       // 批准后能看多久；0 = 长期
  viewers: 4,                // 一条链接同时最多几个人在看（一起看：分享的人自己也算一个）
  devices: 8,                // 一条链接最多几台设备打开过（同一个人在聊天软件里点开、再用浏览器打开，就是两台）
  reasonMin: 10, textMax: 200, nameMax: 20,
  rounds: 3,                 // 主人说一句、申请人回一句，算一轮
  perShare: 3, perLibrary: 20,
  retryDays: 30,             // 被拒绝后多久才能再申请
  openDays: 14,              // 申请没人理，多久自动关闭
  keepDays: 30,              // 结束后多久删掉对话
  perMember: 50,             // 一个成员同时有效的分享
};
const B62 = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
const rand = (n) => Array.from({ length: n }, () => B62[crypto.randomInt(62)]).join("");
const len = (s) => [...s].length;
/** 去掉控制字符和看不见的方向符，空白压成一个 */
const clean = (s) => String(s ?? "").replace(/[\u0000-\u001f\u007f-\u009f​-‏‪-‮⁦-⁩﻿]+/g, " ").replace(/\s+/g, " ").trim();
const eq = (a, b) => { const x = Buffer.from(String(a)), y = Buffer.from(String(b)); return x.length === y.length && crypto.timingSafeEqual(x, y); };

/** isMember(连接码编号)：分享人的连接码还有效吗——被撤销、到期的人，发出去的分享跟着失效 */
export function openShares({ file, webFile, codesFile, filmTitle, fp, isMember = () => true, now = Date.now, log = () => {}, onDevices = () => {} }) {
  let d = { shares: [], requests: [], blocked: [], settings: {} };
  try { d = { ...d, ...JSON.parse(fs.readFileSync(file, "utf8")) }; } catch {}
  const S = () => ({ on: true, requests: true, guest_mbps: 0, name: "", ...d.settings });
  const write = (f, o) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f + ".tmp", JSON.stringify(o), { mode: 0o600 }); fs.renameSync(f + ".tmp", f); };
  const byId = (id) => d.shares.find((s) => s.id === id);
  const live = (s) => !!s && !s.stopped && S().on && now() < s.expires && isMember(s.by);
  const isOpen = (r) => r.state === "pending";
  const bad = (m) => { throw new Error(m); };

  function tidy() {
    const t = now();
    for (const r of d.requests) if (isOpen(r) && t - r.at > RULES.openDays * DAY) Object.assign(r, { state: "expired", closed: t });
    d.requests = d.requests.filter((r) => isOpen(r) || t - r.closed < RULES.keepDays * DAY);
    // 分享过期后再留 30 天（好让申请人回来看结果、分享的人看得到记录），有申请没结束的一直留着
    d.shares = d.shares.filter((s) => t - (s.stopped || s.expires) < RULES.keepDays * DAY || d.requests.some((r) => r.share === s.id));
  }
  function save() {
    tidy();
    write(file, d);
    allow();
  }
  /** 允许谁连进来的名单（给 hazel-net）。变了才写 */
  let was = "";
  function allow() {
    if (!webFile) return;
    const shares = {};
    for (const s of d.shares) {
      // 片子能看到 expires 为止；之后链接还能打开一阵，只用来看申请的结果
      const reqs = d.requests.filter((r) => r.share === s.id), t = now();
      let until = live(s) ? s.expires : 0;
      if (!s.stopped && reqs.length) until = Math.max(until, ...reqs.map((r) => (isOpen(r) ? r.at + RULES.openDays * DAY : r.closed) + RULES.keepDays * DAY));
      if (reqs.some((r) => r.state === "approved" && !r.picked)) until = Math.max(until, t + RULES.keepDays * DAY);
      if (until > t) shares[s.id] = { secret: s.secret, until };
    }
    const doc = { shares, guest_mbps: S().guest_mbps, max: RULES.viewers }, text = JSON.stringify(doc);
    if (text !== was) { write(webFile, doc); was = text; }
  }
  save();
  // 分享人的连接码可能在别处被撤销（App 里、命令行）：半分钟对一次名单
  const timers = [setInterval(save, 6 * 3600e3), setInterval(allow, 30e3)]; for (const t of timers) t.unref?.();

  const link = (s) => `https://hazel.direct/s/#${fp().slice(0, 10)}${s.id}${s.secret}`;   // 指纹只用来找路，10 位够了；真伪靠密钥双向核对
  const talk = (r) => r.msgs.map(({ from, t, at }) => ({ from, t, at }));
  const ownerTurns = (r) => r.msgs.filter((m) => m.from === "owner").length;
  /** 申请人现在能不能说话：主人说过、而且最后一句是主人的 */
  const guestTurn = (r) => isOpen(r) && r.msgs.length > 1 && r.msgs.at(-1).from === "owner";
  const ownerTurn = (r) => isOpen(r) && r.msgs.at(-1).from !== "owner" && ownerTurns(r) < RULES.rounds;
  const gid = (g) => { g = String(g || ""); return /^[0-9A-Za-z_-]{20,64}$/.test(g) ? crypto.createHash("sha256").update(g).digest("hex").slice(0, 24) : bad("请求不完整"); };

  /** 访客带来的 s-<编号>-<密钥> → 分享；不对返回 null */
  function fromToken(tok) {
    const m = /^s-([0-9A-Za-z]{4})-([0-9A-Za-z]{12})$/.exec(String(tok || ""));
    const s = m && byId(m[1]);
    return s && eq(s.secret, m[2]) ? s : null;
  }

  return {
    fromToken, live, settings: S,

    create(entry, { video, ep = 1, days = 7, at = 0 }) {
      if (!S().on) bad("主人关闭了分享");
      const title = filmTitle(video, ep) || bad("影片不存在");
      if (!RULES.days.includes(days)) bad("有效期不对");
      if (d.shares.filter((s) => s.by === entry.id && live(s)).length >= RULES.perMember) bad(`同时有效的分享最多 ${RULES.perMember} 条，先停掉几条`);
      let id; do id = rand(4); while (byId(id));
      const s = { id, secret: rand(12), video, ep, title, by: entry.id, byName: entry.name, created: now(), expires: now() + days * DAY, ...(at > 0 ? { from: Math.floor(at) } : {}), opened: {} };
      d.shares.push(s); save();
      return { id: s.id, link: link(s), title, expires: s.expires };
    },
    mine: (entry) => d.shares.filter((s) => s.by === entry.id).sort((a, b) => b.created - a.created)
      .map((s) => ({ ...brief(s), link: live(s) ? link(s) : "", requests: d.requests.filter((r) => r.share === s.id).map((r) => ({ name: r.name, state: r.state, at: r.at })) })),   // 只给状态，不给对话
    stop(entry, id) {
      const s = byId(id); if (!s || !(entry.admin || s.by === entry.id)) bad("没有这条分享");
      s.stopped ||= now(); save();
    },

    /* ── 访客 ── */
    /** 打开链接：这部片叫什么、谁分享的、还能不能看、我的申请怎么样了 */
    open(s, g) {
      const me = gid(g), ok = live(s);
      if (ok && !s.opened[me]) {
        if (Object.keys(s.opened).length >= RULES.devices) return { state: "full", by: s.byName };
        s.opened[me] = now(); save();
      }
      const r = d.requests.filter((x) => x.share === s.id && x.guest === me).at(-1);
      if (r?.state === "approved" && !r.picked) { r.picked = now(); save(); }
      return {
        state: ok ? "ok" : "expired", title: s.title, by: s.byName, library: S().name, expires: s.expires, from: s.from || 0, ask: S().on && S().requests && !d.blocked.includes(me),
        rules: { reasonMin: RULES.reasonMin, textMax: RULES.textMax, nameMax: RULES.nameMax },
        ...(r ? { request: { state: r.state, name: r.name, at: r.at, msgs: talk(r), canSay: guestTurn(r), ...(r.state === "approved" ? { code: r.code, until: r.until || 0 } : {}) } } : {}),
      };
    },
    apply(s, g, { name, reason }) {
      const me = gid(g), t = now();
      tidy();
      if (!S().on || !S().requests || d.blocked.includes(me) || s.stopped) bad("主人暂时不接受申请");
      name = clean(name); reason = clean(reason);
      if (!name || len(name) > RULES.nameMax) bad(`请填写你的名字，最长 ${RULES.nameMax} 个字`);
      if (len(reason) < RULES.reasonMin) bad(`请写明理由，至少 ${RULES.reasonMin} 个字：你是谁，想看什么`);
      if (len(reason) > RULES.textMax) bad(`最长 ${RULES.textMax} 个字`);
      if (new Set(reason.toLowerCase().replace(/[\s\p{P}]/gu, "")).size < 5) bad("请认真写一句理由，主人要靠它认出你");
      const mine = d.requests.filter((r) => r.guest === me);
      if (mine.some(isOpen)) bad("你已经有一份申请在等主人处理");
      if (mine.some((r) => r.state === "approved" && !(r.until && t > r.until))) bad("你的申请已经通过了");
      if (mine.some((r) => r.state === "denied" && t - r.closed < RULES.retryDays * DAY)) bad(`这次没有通过，${RULES.retryDays} 天后才能再申请`);
      if (d.requests.filter((r) => r.share === s.id && isOpen(r)).length >= RULES.perShare || d.requests.filter(isOpen).length >= RULES.perLibrary) bad("主人暂时不接受申请");
      d.requests.push({ id: rand(8), share: s.id, title: s.title, via: s.byName, guest: me, name, at: t, state: "pending", msgs: [{ from: "guest", t: reason, at: t }] });
      save(); log("[share] 收到一份申请");
    },
    reply(s, g, text) {
      const me = gid(g), r = d.requests.find((x) => x.share === s.id && x.guest === me && isOpen(x)) || bad("没有等待处理的申请");
      if (!guestTurn(r)) bad("等主人回复后才能再说");
      text = clean(text); if (!text) bad("写点什么再发"); if (len(text) > RULES.textMax) bad(`最长 ${RULES.textMax} 个字`);
      r.msgs.push({ from: "guest", t: text, at: now() }); save();
    },

    /* ── 主人 ── */
    admin() {
      tidy();
      return {
        settings: S(), rules: { keyDays: RULES.keyDays, rounds: RULES.rounds, textMax: RULES.textMax }, blocked: d.blocked.length,
        shares: [...d.shares].sort((a, b) => b.created - a.created).map((s) => ({ ...brief(s), by: s.byName })),
        requests: [...d.requests].sort((a, b) => isOpen(b) - isOpen(a) || b.at - a.at)
          .map((r) => ({ id: r.id, name: r.name, title: r.title, video: byId(r.share)?.video || 0, via: r.via, at: r.at, state: r.state, msgs: talk(r), canSay: ownerTurn(r), left: RULES.rounds - ownerTurns(r), until: r.until || 0 })),
      };
    },
    answer({ id, action, text, days }) {
      const r = d.requests.find((x) => x.id === id) || bad("没有这份申请"), t = now();
      if (action === "block") {
        if (!d.blocked.includes(r.guest)) d.blocked = [...d.blocked, r.guest].slice(-1000);
        if (isOpen(r)) Object.assign(r, { state: "denied", closed: t });
        return save();
      }
      if (!isOpen(r)) bad("这份申请已经处理过了");
      if (action === "say") {
        if (!ownerTurn(r)) bad(ownerTurns(r) >= RULES.rounds ? "三轮已经用完，请批准或拒绝" : "等对方回复后再说");
        text = clean(text); if (!text) bad("写点什么再发"); if (len(text) > RULES.textMax) bad(`最长 ${RULES.textMax} 个字`);
        r.msgs.push({ from: "owner", t: text, at: t });
      } else if (action === "deny") Object.assign(r, { state: "denied", closed: t });
      else if (action === "approve") {
        if (!RULES.keyDays.includes(days)) bad("有效期不对");
        const until = days ? t + days * DAY : 0;
        const { code } = addDevice(codesFile, r.name, { until, note: `${r.via} 分享《${r.title}》` });
        Object.assign(r, { state: "approved", closed: t, code, until, device: idOf(code) });
        onDevices();
      } else bad("请求不完整");
      save();
    },
    set(p) {
      const s = { ...d.settings };
      for (const k of ["on", "requests"]) if (k in p) s[k] = p[k] === true || p[k] === "1";
      if ("guest_mbps" in p) { const n = Number(p.guest_mbps); if (!(n >= 0 && n <= 1000)) bad("带宽上限不对"); s.guest_mbps = n; }
      if ("name" in p) s.name = [...clean(p.name)].slice(0, 30).join("");
      d.settings = s; save(); return S();
    },
    unblockAll() { d.blocked = []; save(); },
    close() { timers.forEach(clearInterval); }, allow,
  };
  function brief(s) { return { id: s.id, title: s.title, video: s.video, created: s.created, expires: s.expires, live: live(s), stopped: !!s.stopped, opened: Object.keys(s.opened).length }; }
}

/** 访客能碰的地址：只有那一部片的文件（App 用的 vfile / pfile 也是它）、转码分片、封面、字幕，和分享自己的几个接口 */
export function guestMay(s, pathname) {
  const f = `${s.video}/${s.ep}`;
  return pathname.startsWith("/share/guest/") || pathname === `/media/cover/${s.video}.jpg` || pathname.startsWith(`/media/file/${f}.`) || pathname.startsWith(`/media/vfile/${f}.`) || pathname.startsWith(`/media/pfile/${s.video}/${s.ep}-`) || pathname.startsWith(`/media/hls/${f}/`) || pathname.startsWith(`/media/web/${f}`) || pathname === `/sub/${f}/cues.json`;
}
