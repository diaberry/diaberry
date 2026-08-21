// Prototype-only navigation chrome. Lives in a shadow root so none of its
// styles can touch the design. Hide it with the \ key or ?chrome=0.
(function () {
  if (new URLSearchParams(location.search).get('chrome') === '0') return;
  var LINKS = [{"href":"index.html","label":"Prototype home"},{"href":"onboarding.html","label":"Onboarding"},{"href":"dashboard.html","label":"Diary"}];
  var here = location.pathname.split('/').pop() || 'index.html';

  function mount() {
    var host = document.createElement('div');
    host.setAttribute('data-proto-nav', '');
    host.style.cssText = 'position:fixed;left:14px;bottom:14px;z-index:2147483647';
    var root = host.attachShadow({ mode: 'open' });
    root.innerHTML =
      '<style>' +
      ':host{all:initial}' +
      'nav{display:flex;align-items:center;gap:2px;padding:4px;border-radius:999px;' +
      'background:rgba(255,255,255,.92);backdrop-filter:blur(8px);' +
      'box-shadow:0 1px 2px rgba(60,50,40,.06),0 6px 20px rgba(60,50,40,.10);' +
      'font:500 12px/1 "Figtree","Helvetica Neue",Helvetica,Arial,sans-serif;' +
      'opacity:.34;transition:opacity .18s ease}' +
      'nav:hover,nav:focus-within{opacity:1}' +
      'a{display:block;padding:7px 13px;border-radius:999px;text-decoration:none;' +
      'color:#5F6470;white-space:nowrap;transition:background-color .14s ease,color .14s ease}' +
      'a:hover{background:#F6F1EA;color:#383B42}' +
      'a[aria-current]{background:#E4F2E7;color:#336547}' +
      'span{padding:0 8px 0 6px;color:#A9A6A0;font-size:11px;letter-spacing:.02em}' +
      '</style>' +
      '<nav aria-label="Prototype navigation"><span>PROTOTYPE</span>' +
      LINKS.map(function (l) {
        return '<a href="' + l.href + '"' + (l.href === here ? ' aria-current="page"' : '') +
          '>' + l.label + '</a>';
      }).join('') +
      '</nav>';
    document.body.appendChild(host);

    document.addEventListener('keydown', function (e) {
      if (e.key === '\\' && !/^(INPUT|TEXTAREA)$/.test((e.target || {}).tagName || '')) {
        host.hidden = !host.hidden;
      }
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', mount);
  } else mount();
})();
