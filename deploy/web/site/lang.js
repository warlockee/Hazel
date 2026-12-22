// English is the public default. Use only an explicit choice, never the browser locale.
const root = document.documentElement;
const locale = new URLSearchParams(location.search).get("lang");
const hashLocale = /^#(zh|en)$/i.test(location.hash) ? location.hash.slice(1) : "";
export const zh = /^zh(?:[-_]|$)/i.test(hashLocale || locale || "en");
export const t = (z, e) => (zh ? z : e);
export const notesOf = (r) => (zh ? r.notes : r.notesEn || r.notes) || "";

root.lang = t("zh-CN", "en");
// Retain data-en support for a previous page that is already open during an update.
const title = t(root.dataset.titleZh, root.dataset.titleEn);
if (title) document.title = title;
for (const el of document.querySelectorAll(t("[data-zh]", "[data-en]"))) {
  const text = t(el.dataset.zh, el.dataset.en);
  if (el.tagName === "META") el.content = text;
  else el.innerHTML = text;
}
if (zh) for (const img of document.querySelectorAll("[data-alt-zh]")) {
  img.alt = img.dataset.altZh;
  if (img.dataset.srcZh) img.src = img.dataset.srcZh;
}

const siteHosts = new Set(["hazel.direct", "www.hazel.direct", "get.hazel.direct"]);
const sitePaths = new Set(["/", "/index.html", "/support.html", "/privacy.html", "/speed", "/benchmarks", "/server", "/open-source"]);
for (const a of document.querySelectorAll("a[href]")) {
  const href = a.getAttribute("href");
  if (a.hasAttribute("data-switch")) {
    const next = new URL(location.href);
    next.searchParams.set("lang", t("en", "zh"));
    // Keep invitation data in the fragment on this same page only.
    if (hashLocale) next.hash = "";
    a.href = next.href;
    a.lang = t("en", "zh-CN");
  } else if (href.startsWith("#")) {
    // Local anchors stay local, even after a language change.
    if (hashLocale && href.length > 1) {
      const here = new URL(location.href);
      here.searchParams.set("lang", t("zh", "en"));
      here.hash = href;
      a.href = here.href;
    }
  } else {
    const dest = new URL(href, location.href);
    if (dest.protocol === "https:" && siteHosts.has(dest.hostname) && sitePaths.has(dest.pathname)) {
      dest.searchParams.set("lang", t("zh", "en"));
      a.href = dest.href;
    }
  }
}
window.addEventListener("hashchange", () => {
  if (/^#(en|zh)$/i.test(location.hash) && /^#zh$/i.test(location.hash) !== zh) location.reload();
});
