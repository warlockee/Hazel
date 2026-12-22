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
  });
})();
