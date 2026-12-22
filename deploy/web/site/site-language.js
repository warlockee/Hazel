// Keep the public site in English unless the visitor explicitly chooses Chinese.
// A switch in the page (#en / #zh) takes precedence over an incoming ?lang= link.
(() => {
  const root = document.documentElement;
  const englishTitle = document.title;
  const description = document.querySelector('meta[name="description"]');
  const englishDescription = description.content;
  function displayLanguage() {
    const fragment = location.hash.slice(1);
    const requested = /^(zh|en)$/.test(fragment)
      ? fragment : new URLSearchParams(location.search).get('lang');
    const chinese = /^zh(?:[-_]|$)/i.test(requested || '');
    root.lang = chinese ? 'zh-CN' : 'en';
    document.title = chinese ? root.dataset.titleZh : englishTitle;
    description.content = chinese ? description.dataset.zh : englishDescription;
  }
  displayLanguage();
  window.addEventListener('hashchange', displayLanguage);
})();
