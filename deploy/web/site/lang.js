// 页面语言：浏览器是中文就显示中文（页面里写的就是中文），其它语言换成英文（各元素 data-en 里的内容）。
// 地址后面加 ?lang=en / ?lang=zh 可以强制指定。
export const zh = /^zh/i.test(new URLSearchParams(location.search).get("lang") || navigator.language || "zh");
export const t = (z, e) => (zh ? z : e);
/** 更新说明：清单里 notes 是中文，notesEn 是英文（没写就都用 notes） */
export const notesOf = (r) => (zh ? r.notes : r.notesEn || r.notes) || "";

if (!zh) {
  const root = document.documentElement;
  root.lang = "en";
  if (root.dataset.titleEn) document.title = root.dataset.titleEn;
  for (const el of document.querySelectorAll("[data-en]")) el.innerHTML = el.dataset.en;
}
