/* Enter only on an explicit gesture. Keep the page's theme and scroll position. */
(() => {
  'use strict';
  const root = document.documentElement;
  const ns = 'http://www.w3.org/2000/svg';
  const paths = {
    previous: 'M15 5l-7 7 7 7',
    next: 'M9 5l7 7-7 7',
    night: 'M20.6 14A9 9 0 0 1 10 3.4 9 9 0 1 0 20.6 14Z',
    day: 'M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0ZM12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5',
    fit: 'M3 4v5h5m8 0h5V4M3 20v-5h5m8 0h5v5M8 4l-5 5m13-5 5 5m-18 6 5 5m13-5-5 5',
    fill: 'M4 10V4h6M14 4h6v6M4 14v6h6m4 0h6v-6',
    close: 'M5 5l14 14M19 5 5 19'
  };
  let active;
  const element = (tag, cls, parent) => {
    const node = document.createElement(tag);
    node.className = cls;
    parent.append(node);
    return node;
  };

  function show(trigger) {
    if (active) return;
    const cards = [...trigger.closest('.wallFeature').querySelectorAll('.frameWall')];
    const zh = trigger.closest('.page').id === 'zh';
    const t = (en, cn) => zh ? cn : en;
    const old = [...document.querySelectorAll('body > .page,body > #scheme')].filter(el => !el.inert);
    const events = new AbortController();
    const opts = {signal:events.signal};
    const stage = element('div', '', document.body);
    stage.id = 'gallery-stage';
    stage.classList.add('contain');
    stage.tabIndex = -1;
    stage.setAttribute('role','dialog');
    stage.setAttribute('aria-modal','true');
    stage.setAttribute('aria-label',t('Full-screen gallery','全屏赏画'));
    const image = element('img','canvas-art',stage);
    image.alt = '';
    image.draggable = false;
    const label = element('div','work-label',stage);
    label.setAttribute('aria-live','polite');
    const tools = element('div','stage-tools',stage);
    function button(id, fn) {
      const b = element('button',id,tools);
      b.type = 'button';
      const svg = document.createElementNS(ns,'svg');
      svg.setAttribute('viewBox','0 0 24 24');
      svg.setAttribute('aria-hidden','true');
      const path = document.createElementNS(ns,'path');
      svg.append(path);
      b.append(svg);
      b.addEventListener('click',() => { wake(); fn(); },opts);
      return (icon, title) => {
        path.setAttribute('d',paths[icon]);
        b.title = title;
        b.setAttribute('aria-label', title);
      };
    }
    const buttons = {
      previous:button('previous',() => step(-1)),
      next:button('next',() => step(1)),
      light:button('light',light),
      size:button('size',fit),
      close:button('close',exit)
    };
    buttons.previous('previous', t('Previous painting','上一幅'));
    buttons.next('next', t('Next painting','下一幅'));
    buttons.close('close', t('Exit gallery','退出赏画'));
    let index = Math.max(0, cards.indexOf(trigger));
    let night = Number(getComputedStyle(root).getPropertyValue('--night')) === 1;
    let contain = true, timer, down, slide = 0, native = false, done = false;
    function wake() {
      stage.classList.remove('quiet');
      clearTimeout(timer);
      timer = setTimeout(() => stage.classList.add('quiet'), 2500);
    }
    function render() {
      const card = cards[index], generation = ++slide;
      const name = card.dataset.title;
      label.textContent = name + ' · ' + (night ? t('Moonlight','月夜') : t('Daylight','晨光'));
      buttons.light(night ? 'day' : 'night',night ? t('Show daylight','切换晨光') : t('Show moonlight','切换月夜'));
      buttons.size(contain ? 'fill' : 'fit',contain ? t('Fill the screen (crops the edges)','铺满全屏（会裁掉一点边）') : t('Show the whole painting','看整幅'));
      if (!image.hasAttribute('src')) {
        stage.style.backgroundImage = getComputedStyle(card.querySelector('span'), night ? '::after' : '::before').backgroundImage;
        stage.style.backgroundSize = contain ? 'contain' : 'cover';
        stage.style.backgroundPosition = 'center';
        stage.style.backgroundRepeat = 'no-repeat';
      }
      const next = new Image();
      next.onload = async () => {
        try { await next.decode(); } catch (_) { /* onload already succeeded */ }
        if (done || generation !== slide) return;
        image.src = next.src;
        image.alt = name;
        stage.style.backgroundImage = 'none';
        stage.removeAttribute('data-preview');
      };
      next.onerror = () => {
        if (done || generation !== slide) return;
        const background = getComputedStyle(card.querySelector('span'),night ? '::after' : '::before').backgroundImage;
        const preview = background.match(/^url\(["']?(data:image\/webp;base64,[A-Za-z0-9+/=]+)["']?\)$/);
        if (preview) {
          image.src = preview[1];
          image.alt = name;
          stage.style.backgroundImage = 'none';
          stage.dataset.preview = 'true';
        }
      };
      next.src = night ? card.dataset.night : card.getAttribute('href');
      wake();
    }
    function light() { night = !night; render(); }
    function step(by) { index = (index + by + cards.length) % cards.length; render(); }
    function fit() {
      contain = !contain;
      stage.classList.toggle('contain',contain);
      buttons.size(contain ? 'fill' : 'fit',contain ? t('Fill the screen (crops the edges)','铺满全屏（会裁掉一点边）') : t('Show the whole painting','看整幅'));
      wake();
    }
    function restore() {
      if (done) return;
      done = true;
      clearTimeout(timer);
      events.abort();
      root.classList.remove('gallery-on');
      old.forEach(el => el.inert = false);
      stage.remove();
      active = null;
      if (trigger.isConnected) trigger.focus({preventScroll:true});
    }
    function exit() {
      if (document.fullscreenElement === stage && document.exitFullscreen) {
        document.exitFullscreen().catch(restore).then(restore);
      } else if (document.webkitFullscreenElement === stage && document.webkitExitFullscreen) {
        document.webkitExitFullscreen();
        restore();
      } else restore();
    }
    function fullscreenChanged() {
      if ((document.fullscreenElement || document.webkitFullscreenElement) === stage) native = true;
      else if (native) restore();
    }
    stage.addEventListener('keydown', e => {
      if (e.altKey || e.ctrlKey || e.metaKey) return;
      switch(e.key.toLowerCase()) {
        case 'arrowright': step(1); break;
        case 'arrowleft': step(-1); break;
        case 'd': light(); break;
        case 'f': fit(); break;
        case 'escape': exit(); break;
        case 'tab': {
          wake();
          const list = [...tools.querySelectorAll('button')];
          const pos = list.indexOf(document.activeElement);
          list[pos < 0 ? (e.shiftKey ? list.length - 1 : 0) : (pos + (e.shiftKey ? -1 : 1) + list.length) % list.length].focus();
          break;
        }
        default: wake(); return;
      }
      e.preventDefault();
      e.stopPropagation();
    }, opts);
    stage.addEventListener('pointermove', e => { if(e.pointerType === 'mouse') wake(); },opts);
    stage.addEventListener('pointerdown', e => {
      if (e.isPrimary && e.button === 0 && !tools.contains(e.target)) down = [e.clientX,e.clientY,e.pointerId];
    },opts);
    stage.addEventListener('pointercancel', () => down = null,opts);
    stage.addEventListener('pointerup', e => {
      if (!down || down[2] !== e.pointerId) return;
      const dx = e.clientX - down[0], dy = e.clientY - down[1];
      down = null;
      if (Math.max(Math.abs(dx),Math.abs(dy)) > 36) {
        if (Math.abs(dx) > Math.abs(dy)) step(dx < 0 ? 1 : -1);
        else light();
      } else if (stage.classList.contains('quiet')) wake();
      else { clearTimeout(timer); stage.classList.add('quiet'); }
    },opts);
    document.addEventListener('fullscreenchange',fullscreenChanged,opts);
    document.addEventListener('webkitfullscreenchange',fullscreenChanged,opts);
    window.addEventListener('hashchange',exit,opts);
    window.addEventListener('pagehide',restore,opts);
    active = stage;
    old.forEach(el => el.inert = true);
    root.classList.add('gallery-on');
    stage.focus({preventScroll:true});
    // Fullscreen requires a transient activation. Never wait for the image first.
    try {
      const request = stage.requestFullscreen || stage.webkitRequestFullscreen;
      if (request) Promise.resolve(request.call(stage)).then(fullscreenChanged).catch(() => {});
    } catch (_) { /* Unsupported browsers retain the full-viewport viewer. */ }
    render();
  }

  document.addEventListener('click', e => {
    const trigger = e.target.closest?.('.wallFeature a[data-gallery]');
    if (!trigger || e.ctrlKey || e.shiftKey || e.altKey || e.metaKey || e.button !== 0) return;
    e.preventDefault();
    show(trigger);
  });
})();
