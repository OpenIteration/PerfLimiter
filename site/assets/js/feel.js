/* Rules and functions: web/README.md, “Movement”. */
import { el, quiet } from './lib.js';

export const SPRINGS = { press: [.30, .50, .44], pop: [.34, .35, .38], glide: [.30, .18, .36], lean: [.45, .30, .52], calm: [.28, 0, .34] };
export const LIMITS = { downMs: 80, riseMs: 400, typingMs: 1000, slowFrameMs: 26, framesWatched: 40, tiltDegrees: 2, growPx: 1.5, turnPx: 2.5, perspective: 900, plateScale: 1.015, platePressed: 1.03, iconPressed: [1.10, .88], pull: 3, restDistance: .1, restDegrees: .02 };
const L = LIMITS, root = document.documentElement, now = () => performance.now();
const media = matchMedia.bind(window), plain = [media('(prefers-contrast: more)'), media('(forced-colors: active)')], mouse = media('(hover: hover) and (pointer: fine)');

export function spring(name, t) {
  const [d, b] = SPRINGS[name], w = 2 * Math.PI / d, z = 1 - b, e = Math.exp(-z * w * t);
  if (z === 1) return 1 - e * (1 + w * t);
  const v = w * Math.sqrt(1 - z * z);
  return 1 - e * (Math.cos(v * t) + z * w / v * Math.sin(v * t));
}
const curve = (name) => Array.from({ length: 21 }, (_, i) => (i === 20 ? 1 : spring(name, SPRINGS[name][2] * i / 20)));

let forced = null, cur = 2, lowAt = 0, busyUntil = 0, slow = false, frames = 0;
const raw = () => (quiet() || document.hidden || !document.hasFocus() ? 0 : now() < busyUntil || slow || plain.some((m) => m.matches) || getSelection()?.type === 'Range' ? 1 : 2);
export function level() {
  if (forced !== null) return Math.min(forced, quiet() ? 0 : 2);
  const r = raw();
  if (r <= cur) { if (r !== 2) lowAt = now(); cur = r; } else if (now() - lowAt > L.riseMs) cur = r;
  return cur;
}
export const force = (n) => { forced = n; if (level() < 2) rest(); if (!level()) still(); };
export const pictures = () => frames;

const playing = new Map();
function play(node, part, keys, o) {
  const mine = playing.get(node) ?? {}, a = node.animate(keys, o);
  mine[part]?.cancel(); mine[part] = a; playing.set(node, mine);
  const end = () => { if (mine[part] === a) { delete mine[part]; if (!Object.keys(mine).length) playing.delete(node); } };
  a.finished.then(() => { if (!o.fill) end(); }, end);
}
export const run = (node, name, prop, make, extra) => { if (level()) play(node, prop + (extra?.pseudoElement ?? ''), { [prop]: curve(name).map(make) }, { duration: SPRINGS[name][2] * 1000, easing: 'linear', ...extra }); };

let held = null;
const plate = { pseudoElement: '::before' };
function down(b) {
  if (held || !b || b.disabled || !level()) return;
  held = { b, sign: b.querySelector('svg') };
  const o = { duration: L.downMs, easing: 'ease-out', fill: 'forwards' };
  play(b, 'scale::before', { scale: ['1 1', `${L.platePressed} 1`] }, { ...o, ...plate });
  if (held.sign) play(held.sign, 'scale', { scale: ['1 1', L.iconPressed.join(' ')] }, o);
}
function up() {
  if (!held) return;
  const { b, sign } = held, [x, y] = L.iconPressed;
  held = null;
  if (!level()) return still();
  run(b, 'press', 'scale', (v) => `${Math.max(1, L.platePressed + (1 - L.platePressed) * v)} 1`, plate);
  if (sign) run(sign, 'press', 'scale', (v) => `${x + (1 - x) * v} ${y + (1 - y) * v}`);
}
export function press(e) {
  const space = e.key === ' ';
  if (!/down$/.test(e.type)) up();
  else if (e.key ? !e.repeat && (space || e.key === 'Enter') : !e.button) down(e.target.closest?.(space ? 'button.btn' : '.btn'));
}

class Moving {
  constructor(name, near) { const [d, b] = SPRINGS[name], w = 2 * Math.PI / d; this.k = w * w; this.c = 2 * (1 - b) * w; this.near = near; this.x = this.v = this.to = 0; }
  step(dt) { for (let n = Math.ceil(dt / .004), h = dt / n; n; n--) { this.v += (this.k * (this.to - this.x) - this.c * this.v) * h; this.x += this.v * h; } if (this.done) { this.x = this.to; this.v = 0; } }
  get done() { return Math.abs(this.to - this.x) < this.near && Math.abs(this.v) < Math.max(this.near * 10, .01); }
}
const cards = new WeakMap(), active = new Map();
let at = null, over = [], key = null, until = 0, frame = 0, last = 0, times = [];
export const space = (host, kind = 'card') => { cards.set(host, kind); };

function enter(host, kind) {
  if (active.has(host)) return active.get(host);
  const m = {}, card = kind === 'card', b = host.getBoundingClientRect(), w = b.width / 2, h = b.height / 2, half = Math.max(w, h);
  for (const k of card ? ['x', 'y', 'up', 'lx', 'ly'] : ['x', 'y']) m[k] = new Moving(kind === 'btn' ? 'lean' : 'calm', !card || k[0] === 'l' ? L.restDistance : k === 'up' ? .005 : L.restDegrees);
  const s = { host, kind, m, signs: card ? [] : host.querySelectorAll(kind === 'btn' ? 'svg' : '.layer'), x: b.x, y: b.y, w, h, grow: Math.min(L.plateScale - 1, L.growPx / half), tilt: Math.min(L.tiltDegrees, L.turnPx * L.perspective / half / (w + h) * 180 / Math.PI) };
  active.set(host, s);
  if (card) {
    const look = getComputedStyle(host), tall = host.offsetHeight;
    s.back = el('span', { class: 'f-back', 'aria-hidden': 'true' }, el('i'));
    s.back.style.setProperty('--ground', look.backgroundColor); s.back.style.borderRadius = look.borderRadius;
    host.classList.add('f-on'); host.append(s.back);
    if (host.offsetHeight !== tall) host.prepend(s.back);     // :last-child counted
    if (host.offsetHeight !== tall) { cards.delete(host); drop(s); return null; }     // so did :first-child
  }
  return s;
}
const shift = (s, to) => s.signs.forEach((n, i) => { n.style.translate = to(s.kind === 'btn' ? 1 : -1 - i); if (!n.getAttribute('style')) n.removeAttribute('style'); });
function drop(s) {
  active.delete(s.host);
  s.back?.remove(); s.host.classList.remove('f-on'); if (!s.host.className) s.host.removeAttribute('class');
  shift(s, () => '');
}
const home = (s) => { Object.values(s.m).forEach((m) => { m.to = 0; }); if (s.back) { s.m.lx.to = s.m.lx.x; s.m.ly.to = s.m.ly.x; } };
const rest = () => { cancelAnimationFrame(frame); frame = last = 0; at = null; over = []; times = []; active.forEach(drop); };

function draw(t) {
  frame = 0; frames++;
  const soon = key && now() < until;
  if (level() < 2) { rest(); if (soon) wake(); return; }
  if (soon) { until = 0; go([[key, 'card']], null); }
  if (last) { times.push(t - last); if (times.length === L.framesWatched) { slow = times.sort((a, b) => a - b)[L.framesWatched / 2] > L.slowFrameMs; times = []; } }
  const dt = last ? Math.min(.05, (t - last) / 1000) : 1 / 60;
  last = t;
  for (const s of over) {
    const { m, w, h } = s, side = (v, half) => (at ? Math.max(-1, Math.min(1, v / half - 1)) : 0), x = side(at?.x - s.x, w), y = side(at?.y - s.y, h);
    if (s.kind === 'card') {
      m.x.to = x * s.tilt; m.y.to = -y * s.tilt; m.lx.to = x * w; m.ly.to = y * h;
      if (!m.up.to && !m.up.x) { m.lx.x = m.lx.to; m.ly.x = m.ly.to; }
      m.up.to = 1;
    } else { m.x.to = x * L.pull; m.y.to = y * L.pull; }
  }
  let moving = false;
  for (const s of active.values()) {
    const { m } = s, all = Object.values(m);
    for (const v of all) v.step(dt);
    if (s.back) {
      s.back.style.transform = `perspective(${L.perspective}px) rotateX(${m.y.x.toFixed(3)}deg) rotateY(${m.x.x.toFixed(3)}deg) scale(${1 + s.grow * m.up.x})`;
      s.back.style.setProperty('--up', m.up.x); s.back.style.setProperty('--at', `${m.lx.x}px ${m.ly.x}px`);
    } else shift(s, (k) => `${m.x.x * k}px ${m.y.x * k}px`);
    if (all.every((v) => v.done)) { if (!over.includes(s)) drop(s); } else moving = true;
  }
  if (moving) wake(); else { last = 0; times = []; }
}
const wake = () => { frame ||= requestAnimationFrame(draw); };
const surfaces = (n) => { const all = []; for (let e = n; e instanceof Element; e = e.parentElement) { if (e.matches('.btn-primary, .btn-warm')) all.push([e, 'btn']); if (cards.has(e)) return [...all, [e, cards.get(e)]]; } return all; };
function go(found, place) {
  at = place;
  over = found.map((f) => enter(...f)).filter(Boolean);
  active.forEach((s) => { if (!over.includes(s)) home(s); });
  if (active.size) wake();
}
export function point(x, y, target = document.elementFromPoint(x, y)) {
  const found = surfaces(target);
  if (!found.length && !over.length) return;
  if (level() < 2) { if (active.size) rest(); return; }
  go(found, { x, y });
}
export function still() {
  held = null; rest();
  for (const parts of playing.values()) Object.values(parts).forEach((a) => a.cancel());
  playing.clear();
}

const on = (types, f, target = document) => types.split(' ').forEach((t) => target.addEventListener(t, f, { passive: true, capture: true }));
on('pointerdown pointerup pointercancel keydown keyup', press);
on('pointermove', (e) => { if (e.pointerType === 'mouse' && mouse.matches) point(e.clientX, e.clientY, e.target); });
root.addEventListener('pointerleave', () => go([], null));
const seek = () => { if (key) { until = now() + 900; wake(); } };
on('focusin', (e) => { key = e.target.matches(':focus-visible') && surfaces(e.target).find((f) => f[1] === 'card')?.[0]; seek(); });
on('focusout', () => { key = null; if (!at) go([], null); });
on('scroll', () => { busyUntil = Math.max(busyUntil, now() + 150); if (active.size) rest(); seek(); });
on('input', () => { busyUntil = now() + L.typingMs; });
on('blur', still, window);
on('resize', rest, window);
on('visibilitychange', () => { slow = false; if (document.hidden) still(); });
on('viewchange', () => { if (quiet()) still(); }, window);
for (const m of [media('(prefers-reduced-motion: reduce)'), ...plain]) m.addEventListener('change', still);
root.classList.add('feel');
