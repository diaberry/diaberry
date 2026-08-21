#!/usr/bin/env node
// Builds `prototype/` — a self-contained, clickable HTML prototype from the
// Design artboards in this folder. Re-run after editing any .dc.html.
//
//   node build-prototype.mjs
//
// What it changes relative to the raw artboards:
//   1. React/ReactDOM are served from ./vendor instead of unpkg (works offline)
//   2. Figtree is served from ./vendor/fonts instead of Google Fonts
//   3. Files are renamed to plain .html and cross-links are rewritten
//   4. A small prototype nav chrome is injected (shadow DOM, no CSS bleed)

import { readFileSync, writeFileSync, mkdirSync, rmSync, cpSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = dirname(fileURLToPath(import.meta.url));
const OUT = join(ROOT, 'prototype');
const DS = '_ds/humane-system-bd2e4ba1-ec3c-4ac0-ae74-ef4535442e34';

// artboard source -> prototype page
const SCREENS = [
  { src: 'Diaberry Onboarding.dc.html', out: 'onboarding.html', title: 'Diaberry — Onboarding' },
  { src: 'Diabetes Dashboard.dc.html', out: 'dashboard.html', title: 'Diaberry — Diary' },
];

const NAV = [
  { href: 'index.html', label: 'Prototype home' },
  { href: 'onboarding.html', label: 'Onboarding' },
  { href: 'dashboard.html', label: 'Diary' },
];

// The Diaberry mark, inlined so no page ever requests /favicon.ico.
const FAVICON =
  '<link rel="icon" href="data:image/svg+xml,' +
  encodeURIComponent(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 36 36">' +
      '<circle cx="18" cy="18" r="17" fill="#6BA076"/>' +
      '<path d="M23.4 9.4 26.3 16.6 34.1 17.1 28.1 22.1 30 29.7 23.4 25.5 16.8 29.7 18.7 22.1 12.7 17.1 20.5 16.6Z" ' +
      'fill="#FBF8F7" stroke="#FBF8F7" stroke-width="2.2" stroke-linejoin="round" ' +
      'clip-path="circle(14px at 18px 18px)"/></svg>',
  ) +
  '">';

// Loading React ourselves short-circuits the runtime's unpkg fetch
// (loadReactUmd() bails out early when window.React already exists).
const REACT_TAGS =
  '<script src="./vendor/react.production.min.js"></script>\n' +
  '<script src="./vendor/react-dom.production.min.js"></script>';

// HTML attribute names are lowercased by the parser, so `onChange` on an
// <x-import> reaches the component as `onchange` and never binds — which is
// why the Patterns/Appointments/Reports tabs did nothing. The dc-runtime
// encodes camelCase attributes as `sc-camel-on-change` and decodes them back
// with kebabToCamel(); it normally recovers them by re-fetching the page
// source at boot. We do that encoding here instead, at build time, so the
// prototype never depends on that re-fetch. Same regex the runtime uses.
const CAMEL_ATTR_RE = /(\s)([a-z]+[A-Z][A-Za-z0-9]*)(\s*=)/g;
function encodeCamelAttrs(html) {
  return html.replace(
    CAMEL_ATTR_RE,
    (_, sp, name, eq) => sp + 'sc-camel-' + name.replace(/[A-Z]/g, (c) => '-' + c.toLowerCase()) + eq,
  );
}

// Only the <x-dc> template gets encoded — never the <script> logic below it.
function encodeTemplateRegion(html) {
  const open = /<x-dc(?:\s[^>]*)?>/.exec(html);
  const close = html.lastIndexOf('</x-dc>');
  if (!open || close === -1) throw new Error('could not locate the <x-dc> template region');
  const head = html.slice(0, open.index + open[0].length);
  const body = html.slice(open.index + open[0].length, close);
  return head + encodeCamelAttrs(body) + html.slice(close);
}

function assertExists(p) {
  if (!existsSync(join(ROOT, p))) throw new Error(`missing required file: ${p}`);
}

// ---------------------------------------------------------------- scaffold
rmSync(OUT, { recursive: true, force: true });
mkdirSync(OUT, { recursive: true });

for (const p of ['support.js', DS, 'vendor']) assertExists(p);
cpSync(join(ROOT, 'support.js'), join(OUT, 'support.js'));
cpSync(join(ROOT, DS), join(OUT, DS), { recursive: true });
cpSync(join(ROOT, 'vendor'), join(OUT, 'vendor'), { recursive: true });

// -------------------------------------------------- point fonts at ./vendor
const fontsCssPath = join(OUT, DS, 'tokens/fonts.css');
let fontsCss = readFileSync(fontsCssPath, 'utf8');
fontsCss = fontsCss.replace(
  /@import url\('https:\/\/fonts\.googleapis\.com[^']*'\);?/,
  "@import url('../../../vendor/fonts/figtree.css');",
);
if (fontsCss.includes('fonts.googleapis.com')) throw new Error('font @import rewrite failed');
writeFileSync(fontsCssPath, fontsCss);

// ---------------------------------------------------- prototype nav chrome
writeFileSync(
  join(OUT, 'proto-nav.js'),
  `// Prototype-only navigation chrome. Lives in a shadow root so none of its
// styles can touch the design. Hide it with the \\ key or ?chrome=0.
(function () {
  if (new URLSearchParams(location.search).get('chrome') === '0') return;
  var LINKS = ${JSON.stringify(NAV)};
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
      if (e.key === '\\\\' && !/^(INPUT|TEXTAREA)$/.test((e.target || {}).tagName || '')) {
        host.hidden = !host.hidden;
      }
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', mount);
  } else mount();
})();
`,
);

// ------------------------------------------------------------ build screens
for (const s of SCREENS) {
  assertExists(s.src);
  let html = readFileSync(join(ROOT, s.src), 'utf8');
  const before = html;

  // 1. load React from ./vendor before the runtime boots
  html = html.replace(
    '<script src="./support.js"></script>',
    `${REACT_TAGS}\n<script src="./support.js"></script>`,
  );
  if (html === before) throw new Error(`${s.src}: could not inject the React tags`);

  // 1b. preserve camelCase attributes through the HTML parser
  html = encodeTemplateRegion(html);

  // 2. give the page a real title
  html = html.replace(
    '<meta name="viewport" content="width=device-width, initial-scale=1">',
    `<meta name="viewport" content="width=device-width, initial-scale=1">\n<title>${s.title}</title>\n${FAVICON}`,
  );

  // 3. rewrite cross-artboard links to the built filenames
  for (const t of SCREENS) {
    html = html.split(t.src).join(t.out);
  }

  // 4. inject the prototype nav
  html = html.replace('</body>', '<script src="./proto-nav.js"></script>\n</body>');

  writeFileSync(join(OUT, s.out), html);
  console.log(`  built ${s.out.padEnd(18)} <- ${s.src}`);
}

// -------------------------------------------------------------- index page
writeFileSync(join(OUT, 'index.html'), indexHtml());
console.log('  built index.html');
console.log(`\nprototype/ ready. Serve it:\n  npx serve prototype   (or: python3 -m http.server -d prototype 8080)`);

function indexHtml() {
  const card = (href, kicker, title, body, points) => `
      <a class="card" href="${href}">
        <span class="kicker">${kicker}</span>
        <span class="h">${title}</span>
        <span class="p">${body}</span>
        <ul>${points.map((p) => `<li>${p}</li>`).join('')}</ul>
        <span class="go">Open${arrow()}</span>
      </a>`;

  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Diaberry — Clickable Prototype</title>
${FAVICON}
<link rel="stylesheet" href="${DS}/styles.css">
<style>
  html,body{margin:0;background:var(--paper)}
  body{font-family:var(--font-sans);color:var(--ink-600);-webkit-font-smoothing:antialiased;
       display:flex;justify-content:center;padding:64px 24px 96px}
  main{width:100%;max-width:820px;display:flex;flex-direction:column;gap:34px}
  header{display:flex;flex-direction:column;align-items:center;gap:16px;text-align:center}
  h1{font:var(--fw-regular) 34px/1.15 var(--font-sans);color:var(--ink-800);margin:0}
  .sub{font-size:17px;color:var(--ink-500);max-width:46ch;text-wrap:pretty;margin:0}
  .grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(330px,1fr));gap:16px}
  .card{display:flex;flex-direction:column;gap:9px;text-decoration:none;
        background:var(--surface-card);border:1px solid transparent;border-radius:var(--radius-page);
        padding:28px 30px 24px;box-shadow:var(--shadow-card);
        transition:border-color .16s ease,box-shadow .18s ease,transform .18s ease}
  .card:hover{border-color:var(--green-200);box-shadow:var(--shadow-pop);transform:translateY(-2px)}
  .kicker{font-size:11px;letter-spacing:.08em;text-transform:uppercase;color:var(--ink-300)}
  .h{font:var(--fw-regular) 22px/1.25 var(--font-sans);color:var(--ink-800)}
  .p{font-size:15px;line-height:1.55;color:var(--ink-500);text-wrap:pretty}
  .card ul{margin:6px 0 0;padding-left:18px;display:flex;flex-direction:column;gap:5px}
  .card li{font-size:13.5px;color:var(--ink-400);line-height:1.45}
  .go{display:inline-flex;align-items:center;gap:6px;margin-top:12px;
      font-size:14px;font-weight:500;color:var(--green-700)}
  .card:hover .go{color:var(--green-600)}
  .go svg{transition:transform .16s ease}
  .card:hover .go svg{transform:translateX(3px)}
  .note{background:var(--tint-cool);border-radius:var(--radius-card);padding:20px 24px;
        display:flex;flex-direction:column;gap:8px}
  .note b{color:var(--ink-700);font-weight:600;font-size:14px}
  .note p{margin:0;font-size:13.5px;line-height:1.6;color:var(--ink-500)}
  kbd{font:500 12px var(--font-mono);background:var(--white);border:1px solid var(--border-subtle);
      border-bottom-width:2px;border-radius:5px;padding:1px 5px;color:var(--ink-600)}
</style>
</head>
<body>
<main>
  <header>
    <svg width="72" height="72" viewBox="0 0 76 76" fill="none" role="img" aria-label="Diaberry">
      <clipPath id="d"><circle cx="38" cy="38" r="17"/></clipPath>
      <circle cx="38" cy="38" r="17" fill="var(--green-500)"/>
      <path clip-path="url(#d)" d="M 44.6 27.4 L 48.1 36.2 L 57.6 36.8 L 50.3 42.9 L 52.6 52.1 L 44.6 47.0 L 36.6 52.1 L 38.9 42.9 L 31.6 36.8 L 41.1 36.2 Z"
            fill="var(--paper)" stroke="var(--paper)" stroke-width="2.6" stroke-linejoin="round"/>
      <circle cx="38" cy="38" r="27" fill="none" stroke="var(--warm-200)" stroke-width="3"/>
    </svg>
    <h1>Diaberry — clickable prototype</h1>
    <p class="sub">Both screens are live and fully interactive. Nothing is a static image.</p>
  </header>

  <div class="grid">
${card('onboarding.html', 'Flow · 10 steps', 'Onboarding', 'Sign-up from the welcome screen through to the account confirmation.', ['Type a name, date of birth, upload a photo', 'Pick diabetes type and units (mmol/L ⇄ mg/dL)', 'Drag your target range and watch the preview recolour', 'Finishes by handing you into the diary'])}
${card('dashboard.html', 'App · 6 views', 'The diary', 'The full dashboard: daily traces, patterns, appointments, reports and profile.', ['Switch views, scrub the day, jump by date', 'Tag days, write notes, add appointments', 'Build a report and export CSV or JSON', 'Edit profile, units and Nightscout settings'])}
  </div>

  <div class="note">
    <b>Notes</b>
    <p>Every screen carries a small <em>PROTOTYPE</em> pill in the bottom-left corner for jumping between them. Press <kbd>\\</kbd> to hide it, or add <code>?chrome=0</code> to the URL.</p>
    <p>React and the Figtree webfont are bundled in <code>vendor/</code>, so this runs with no network access. It does need to be served over HTTP — <code>file://</code> will not work.</p>
    <p>All data is generated in-browser and seeded, so the charts look the same every time. Rebuild after editing an artboard with <code>node build-prototype.mjs</code>.</p>
  </div>
</main>
</body>
</html>
`;
}

function arrow() {
  return '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" aria-hidden="true">' +
    '<path d="M3 8h9M8.5 4.5 12 8l-3.5 3.5" stroke="currentColor" stroke-width="1.6" ' +
    'stroke-linecap="round" stroke-linejoin="round"/></svg>';
}
