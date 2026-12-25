// 明暗：默认跟系统；手动切过就记住，hazel.direct 和 get.hazel.direct 之间也一致（存在 .hazel.direct 的 cookie 里，只记明 / 暗）。
// #scheme 勾上 = 和系统相反（样式里就是这么写的，不开脚本也能切）
(() => {
  const box = document.getElementById("scheme"), dark = matchMedia("(prefers-color-scheme: dark)");
  if (!box) return;
  const kept = /(?:^|; )hazel-tone=(day|night)/.exec(document.cookie)?.[1];
  if (kept) box.checked = (kept === "night") !== dark.matches;
  box.addEventListener("change", () => {
    const night = box.checked !== dark.matches;
    const home = /(^|\.)hazel\.direct$/.test(location.hostname) ? "; Domain=hazel.direct; Secure" : "";
    document.cookie = `hazel-tone=${night ? "night" : "day"}; Path=/; Max-Age=31536000; SameSite=Lax${home}`;
    document.documentElement.classList.add("toned");
  });

  // 首页：点哪个昼夜开关都一样，新的天色从画里的太阳（看不见画时从按钮）那儿铺开。不支持的浏览器、不要动画的人照旧淡入
  const root = document.documentElement, still = matchMedia("(prefers-reduced-motion: reduce)");
  if (kept) root.classList.add("toned"); // 切过的人不用再提示
  addEventListener("DOMContentLoaded", () => {
    if (!document.querySelector(".horizon")) return;
    // 夜里那幅画平时不载；先取来，点下去就不用等
    const night = new Image(), load = () => { night.src ||= "img/hero-night.webp"; };
    if (!navigator.connection?.saveData) addEventListener("load", () => setTimeout(load, 1200));
    const flip = () => { box.checked = !box.checked; box.dispatchEvent(new Event("change")); };
    let busy = false;
    document.addEventListener("click", async (e) => {
      const from = e.target.closest?.('label[for="scheme"]');
      if (!from) return;
      e.preventDefault();
      if (busy) return;
      busy = true;
      try {
        load();
        await Promise.race([night.decode().catch(() => {}), new Promise((r) => setTimeout(r, 700))]);
        if (!document.startViewTransition || still.matches) return flip();
        const spot = from.parentElement.querySelector(".sunspot") ?? from, b = spot.getBoundingClientRect();
        const x = b.left + b.width / 2, y = b.top + b.height / 2, r = Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y));
        root.classList.add("toning");
        const t = document.startViewTransition(flip);
        await t.ready;
        root.animate({ clipPath: [`circle(0px at ${x}px ${y}px)`, `circle(${r}px at ${x}px ${y}px)`] }, { duration: 950, easing: "cubic-bezier(.45,0,.25,1)", pseudoElement: "::view-transition-new(root)" });
        await t.finished;
      } catch {} finally {
        root.classList.remove("toning");
        busy = false;
      }
    });
    // 页头和画上的开关都滚走了，右上角留一个
    const float = document.querySelector(".mastnav .tone").cloneNode(true), seen = new Set();
    float.classList.add("tone-float");
    document.querySelector(".page").parentElement.append(float);
    const io = new IntersectionObserver((es) => {
      for (const e of es) e.isIntersecting ? seen.add(e.target) : seen.delete(e.target);
      float.classList.toggle("on", !seen.size);
    });
    document.querySelectorAll(".mastnav .tone, .skylight, .wallFoot .tone").forEach((el) => io.observe(el));
  });
})();
