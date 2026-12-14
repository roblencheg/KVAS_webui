(() => {
  'use strict';
  if (location.port || self !== top || document.getElementById('kvas-launcher')) return;
  const router = '192.168.1.1';
  if (![router, 'my.keenetic.net'].includes(location.hostname)) return;
  const host = document.createElement('div');
  host.id = 'kvas-launcher';
  const shadow = host.attachShadow({mode:'open'});
  const style = document.createElement('style');
  style.textContent = `
    :host{display:block;box-sizing:border-box}
    a{box-sizing:border-box;display:flex;gap:9px;align-items:center;text-decoration:none;
      font:inherit;color:inherit;height:100%;width:100%;padding:0 26px;white-space:nowrap}
    a:hover,a:focus-visible{background:#129bd829;color:#139ed7}
    span{font:18px Arial;color:#039fdb}
    :host([floating]){position:fixed!important;right:16px;bottom:18px;z-index:1000}
    :host([floating]) a{background:#1b2534;color:#e1e8f0;border:1px solid #029edc;border-radius:5px;
      height:40px;font:500 15px Arial,sans-serif;padding:0 14px;box-shadow:0 2px 7px #0002}
    :host([floating]) a:hover{background:#30415b}`;
  const link = document.createElement('a');
  link.href = 'https://' + router + ':8787/';
  link.target = '_blank';
  link.rel = 'noopener noreferrer';
  link.title = 'Открыть KVAS WebUI в новой вкладке';
  const arrow = document.createElement('span');
  arrow.textContent = '↗';
  link.append('КВАС', arrow);
  shadow.append(style, link);
  function place() {
    if (!document.body) return;
    if (host.isConnected && !host.hasAttribute('floating')) return;
    if (document.querySelector('input[type="password"]')) { host.remove(); return; }
    const candidates = Array.from(document.querySelectorAll('a,li,button,[role="menuitem"],nav span,aside span,[class*="menu"]'));
    const match = re => candidates.find(el => el.children.length < 5 && re.test(el.textContent.trim()) && el.getBoundingClientRect().width > 40);
    const anchor = match(/^(Монитор Wi[-‑]?Fi|Wi[-‑]?Fi monitor)$/i) || match(/^(Системный монитор|System dashboard|Dashboard)$/i);
    if (anchor) {
      let row = anchor.closest('li') || anchor.closest('a,button,[role="menuitem"]') || anchor;
      const rect = row.getBoundingClientRect();
      if (rect.width >= 125 && rect.width < 410 && rect.height >= 20 && rect.height < 78 && rect.left < 100 && !row.closest('form')) {
        const css = getComputedStyle(anchor);
        host.removeAttribute('floating');
        host.style.cssText = 'height:'+rect.height+'px;font:'+css.fontSize+' '+css.fontFamily+';color:'+css.color;
        const offset = Math.round(anchor.getBoundingClientRect().left - rect.left + parseFloat(css.paddingLeft || '0'));
        link.style.paddingLeft = (offset > 10 && offset < 85 ? offset : 26) + 'px';
        row.after(host);
        return;
      }
    }
    if (!host.isConnected && (/keenetic/i.test(document.title) || anchor || document.querySelector('a[href*="dashboard"]'))) {
      host.setAttribute('floating','');
      host.style.cssText = '';
      link.style.paddingLeft = '';
      document.body.append(host);
    }
  }
  let queued = false;
  function schedule() {
    if (queued) return;
    queued = true;
    requestAnimationFrame(() => { queued = false; place(); });
  }
  const watch = new MutationObserver(changes => {
    if (host.isConnected && !host.hasAttribute('floating')) return;
    if (changes.some(c => Array.from(c.addedNodes).some(n => n.nodeType === 1 && n !== host)
        || Array.from(c.removedNodes).some(n => n === host || n.contains(host) || n.nodeName === 'FORM'))) schedule();
  });
  watch.observe(document.documentElement, {childList:true,subtree:true});
  window.addEventListener('resize', schedule);
  window.addEventListener('hashchange', schedule);
  place();
})();
