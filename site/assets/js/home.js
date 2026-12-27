import { $, $$, el, day, inline, latestRelease, recordedRelease, megabytes, readNotes, share, offline, feel, CANCELLED, RELEASES } from './lib.js';
import { initDemo } from './demo.js';
import { initKeep } from './keep.js';
import { initApps } from './apps.js';
import { initSupport } from './support.js';
import { reel, watch } from './reel.js';

/* Old links: the first version of this site was one long page. Its extra sections live in the guide. */
const IN_GUIDE = ['gpu-control', 'cpu-control', 'fan-control', 'restore', 'sleep', 'bench-table', 'llm-table', 'core-20', 'ai-h'];
function follow() {
  let id = '';
  try { id = decodeURIComponent(location.hash.slice(1)); } catch { return; }
  if (IN_GUIDE.includes(id)) { location.replace(`./guide.html#${id}`); return; }
  const target = id && document.getElementById(id);
  if (target instanceof HTMLDetailsElement) { target.open = true; target.scrollIntoView(); }
}
addEventListener('hashchange', follow);

/* ---- downloads ---- */
/* The page is written with the recorded release: its version and files (web/check.py). GitHub's newest stable release
   takes their place when it answers with a DMG. When it doesn't, data/release.json is what the buttons offer. */
async function initRelease() {
  const r = await latestRelease();
  const files = r?.dmg ? r : await recordedRelease();
  if (files?.dmg) {
    $$('[data-download]').forEach((a) => { a.href = files.dmg.url; });
    $('#release-meta').textContent = ` · Version ${files.version}${files.dmg.size ? `, ${megabytes(files.dmg.size)}` : ''}`;
    $$('[data-download]').forEach((a) => a.addEventListener('click', () => { $('#after-download').hidden = false; }));
    // Never a ZIP or checksum of another version beside this DMG: a missing one is looked for on the releases page.
    for (const kind of ['zip', 'sha']) $(`[data-asset="${kind}"]`).href = files[kind]?.url ?? `${RELEASES}/latest`;
    $('#sum-cmd').textContent = `shasum -a 256 -c ${files.sha?.name ?? `PerfLimiter-${files.version}.dmg.sha256`}`;
  }
  if (!r) {
    if (offline()) $('#release-notes').replaceChildren(el('p', { text: 'You’re offline, so the latest version couldn’t be checked. The download links open GitHub once you’re connected.' }));
    return;
  }

  // A short update: the introduction and the first headlines, as plain text nodes.
  const notes = readNotes(r.notes), items = notes.filter((n) => n.type === 'li').slice(0, 3);
  const intro = notes[0]?.type === 'p' ? notes[0] : null;
  if (!intro && !items.length) return;
  $('#release-notes').replaceChildren(
    el('h3', {}, el('a', { href: r.url, text: `Version ${r.version}` }), r.date ? el('time', { datetime: r.date, text: day(r.date) }) : null),
    ...(intro ? [inline(el('p'), intro.text)] : []),
    ...(items.length ? [el('ul', {}, ...items.map((n) => inline(el('li'), n.text)))] : []));
}
$('#after-download button').addEventListener('click', () => { $('#after-download').hidden = true; });
$$('#after-download a').forEach((a) => a.addEventListener('click', () => { $('#after-download').hidden = true; }));

/* ---- film ---- */
const player = $('#player');
$('[data-play]').addEventListener('click', (e) => {
  e.preventDefault();
  $('#film').scrollIntoView();
  player.controls = true; player.focus({ preventScroll: true });
  player.play().catch(() => { /* the visible controls remain */ });
});
const big = $('#big-play');
/* One play button at a time: the film's own controls appear once it starts. */
big.hidden = false; player.controls = false;
big.addEventListener('click', () => { player.controls = true; player.focus({ preventScroll: true }); player.play().catch(() => { /* the visible controls remain */ }); });
player.addEventListener('play', () => { big.hidden = true; player.controls = true; });
const broken = () => { player.controls = true; big.hidden = true; $('#film-error').hidden = false; };
player.addEventListener('error', broken);
$('source', player).addEventListener('error', broken);
watch(player);
reel($('#oc-film'));
// The way to the Overclock film ends at its play button, so that the note about its light is read first.
$$('[data-watch]').forEach((a) => a.addEventListener('click', (e) => { e.preventDefault(); $('#oc-film-warn').scrollIntoView({ block: 'start' }); const b = $('#oc-film .reel-play'); (b.hidden ? $('#oc-player') : b).focus({ preventScroll: true }); }));

/* ---- menu, enlarged screenshots, sharing ---- */
const menu = $('.menu');
menu.addEventListener('click', (e) => { if (e.target.closest('a')) menu.open = false; });
menu.addEventListener('keydown', (e) => { if (e.key === 'Escape') { menu.open = false; $('summary', menu).focus(); } });
document.addEventListener('click', (e) => { if (!menu.contains(e.target)) menu.open = false; });

const viewer = $('#viewer');
$$('[data-zoom]').forEach((b) => b.addEventListener('click', () => {
  const img = $('img', viewer), d = b.dataset;
  img.src = d.zoom; img.width = d.w; img.height = d.h; img.alt = d.alt;
  viewer.classList.toggle('tall', Number(d.h) > Number(d.w));
  b.focus({ preventScroll: true });        // Safari does not focus a clicked button; closing returns here
  viewer.showModal();
}));
$('.close', viewer).addEventListener('click', () => viewer.close());
viewer.addEventListener('click', (e) => { if (e.target === viewer || e.target.classList.contains('scroller')) viewer.close(); });

$('#share-app').addEventListener('click', async () => {
  const url = 'https://openiteration.github.io/PerfLimiter/';
  const res = await share({ title: 'PerfLimiter', text: 'A free, open-source app for Apple Silicon Macs with an experimental GPU power target.', url });
  $('#share-app-status').textContent = { shared: 'Thank you.', cancelled: CANCELLED, copied: 'Link copied. Thank you.', checked: 'Link copied. Thank you.' }[res] ?? `Couldn’t copy. The address is ${url}`;
});

feel();
initKeep();
initApps();
initSupport();
initRelease();
/* A link to a section below the tour is lined up under the header as soon as the page is laid out. Every part keeps its place while figures and pictures load, so this doesn't wait for them,
   and it never moves a visitor who has used the page or whose place the browser brought back. tour.js does the same for the chapters. */
const lineUp = () => {
  const node = location.hash.length > 1 && !['#donate', '#top'].includes(location.hash) && document.getElementById(location.hash.slice(1));
  if (!node || node.closest('#tour') || !window.perflimiterView.untouched()) return;
  if (Math.abs(node.getBoundingClientRect().top - (parseFloat(getComputedStyle(document.documentElement).scrollPaddingTop) || 0) - (parseFloat(getComputedStyle(node).scrollMarginTop) || 0)) > 2) node.scrollIntoView({ behavior: 'instant' });
};
follow();
lineUp();
addEventListener('load', lineUp, { once: true });
await initDemo();
lineUp();
