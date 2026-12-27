// Tests of the page's movement (site/assets/js/feel.js): the figures of feel.json, Reduce Motion and the simple view, that nothing runs
// when nobody moves, that a click is never late, and that nothing is left on the page.
// Usage: web/stage.sh && node web/feel.test.mjs [build/site]      see web/README.md for the tools
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { gzipSync } from 'node:zlib';
import path from 'node:path';
import { serve } from './serve.mjs';

const here = (f) => new URL(f, import.meta.url), read = (f) => readFileSync(here(f), 'utf8');
let passed = 0, failed = 0;
const is = (ok, name, extra = '') => { if (ok) passed++; else { failed++; console.log(`  FAIL ${name} ${extra}`); } };

/* ---- the sources ---- */
const js = read('../site/assets/js/feel.js'), css = read('../site/assets/home.css'), want = JSON.parse(read('feel.json'));
const plateRules = css.slice(css.indexOf('/* The plate behind the words of a card'), css.indexOf('/* header */')), part = plateRules + css.slice(css.indexOf('/* The springs of web/feel.json'), css.indexOf('.paper {'));
const packed = (x) => gzipSync(x, { level: 9 }).length, weight = packed(js) + packed(css) - packed(css.replace(plateRules, ''));
is(weight <= 4096, 'the kit weighs 4 kB at most', String(weight));
const look = read('../site/assets/js/look.js');
is(packed(look) <= 1600, 'what the pages do with it weighs 1.6 kB at most', String(packed(look)));
is(weight + packed(look) <= 5600, 'and both together 5.6 kB', String(weight + packed(look)));
is(!/setInterval|setTimeout|requestAnimationFrame|preventDefault|stopPropagation|\.focus\(|fetch\(|https?:|Audio|vibrate/.test(look), 'and has no timer, loop, request or sound of its own');
is(!/setInterval|setTimeout|preventDefault|stopPropagation|\.focus\(|fetch\(|https?:|Audio|vibrate/.test(js), 'no timers, no held back clicks, no focus taken, no requests, no sound');
// Only transform, translate, rotate, scale and opacity may move. What moved something else before the kit is on this list: to be replaced, not copied.
const OLD = { 'home.css': ['background', 'box-shadow', 'color', 'background-size', 'width'], 'tour.css': ['stroke-dasharray', 'visibility', 'background', 'color'] };
for (const [file, old] of Object.entries(OLD)) {
  const text = read(`../site/assets/${file}`).replace(/\/\*[\s\S]*?\*\//g, '');
  const moved = [...text.matchAll(/transition:\s*([^;}]+)/g)].flatMap((m) => m[1].replace(/\([^)]*\)/g, '').split(',').map((x) => x.trim().split(/\s+/)[0])).filter((x) => !/^(none|transform|translate|rotate|scale|opacity|allow-discrete)$/.test(x));
  is(moved.every((x) => old.includes(x)), `${file} moves nothing new`, [...new Set(moved)].join());
  is(!/\binfinite\b/.test(text), `${file}: no endless movement`);
}
is(!/backdrop-filter|filter:/.test(part), 'no blur');
const luma = (h) => { const [r, g, b] = [0, 2, 4].map((i) => parseInt(h.slice(i, i + 2), 16) / 255).map((v) => (v <= .04045 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4)); return .2126 * r + .7152 * g + .0722 * b; };
const mix = (top, a, under) => [0, 2, 4].map((i) => Math.round(parseInt(top.slice(i, i + 2), 16) * a + parseInt(under.slice(i, i + 2), 16) * (1 - a)).toString(16).padStart(2, '0')).join('');
for (const [name, block] of [['carbon', css.match(/:root, \.carbon \{([\s\S]*?)\n\}/)[1]], ['paper', css.match(/\n\.paper \{\n([\s\S]*?)\n\}/)[1]]]) {
  const token = (t) => block.match(new RegExp(`--${t}: #(\\w+)`))[1], lit = token('lit');
  for (const ground of ['bg', 'raise', 'float']) for (const word of ['text', 'soft', 'dim']) {
    const a = luma(token(word)), b = luma(mix(lit.slice(0, 6), parseInt(lit.slice(6), 16) / 255, token(ground))), ratio = (Math.max(a, b) + .05) / (Math.min(a, b) + .05);
    is(ratio >= 4.5, `${name}: --${word} in the light on --${ground}`, ratio.toFixed(2));
  }
}

/* ---- the page ---- */
const req = createRequire(process.env.WEB_TOOLS ? path.join(process.env.WEB_TOOLS, 'x.js') : import.meta.url);
const { chromium, webkit } = req('playwright');
const server = await serve(process.argv[2] ?? 'build/site'), base = `http://127.0.0.1:${server.address().port}/PerfLimiter/`;
const shots = process.env.SHOTS;
for (const [name, type, opts] of [['chrome', chromium, { channel: 'chrome' }], ['webkit', webkit, {}]]) {
  const browser = await type.launch(opts);
  const open = async (url, { simple, wait = true, ...ctx } = {}) => {
    const c = await browser.newContext({ viewport: { width: 1280, height: 800 }, ...ctx }), asked = [], errors = [];
    await c.route((u) => u.hostname !== '127.0.0.1', (r) => r.abort());
    if (simple) await c.addInitScript(() => localStorage.setItem('pl:view', 'simple'));
    const p = await c.newPage();
    p.on('request', (r) => { if (/\/(feel|look)\.js$/.test(r.url())) asked.push(r.url()); });
    p.on('pageerror', (e) => errors.push(e.message));
    await p.goto(base + url, { waitUntil: 'load' });
    if (wait) await p.waitForFunction(() => document.documentElement.classList.contains('feel'));
    // A card of the page's own colours to try the depth on, and the kit at hand.
    await p.evaluate(async (w) => {
      document.querySelector('main').insertAdjacentHTML('afterbegin', '<div id="probe" class="paper"><div class="try" tabindex="0"><h3>A card</h3><p>Words that stand still.</p></div></div>');
      const card = document.querySelector('.try'), box = document.querySelector('#probe').style;
      box.cssText = 'position:fixed;left:40px;top:120px;z-index:50;padding:30px'; card.style.cssText = 'width:320px;padding:20px;border-radius:16px;background:var(--raise)';
      if (w) { window.kit = await import('./assets/js/feel.js'); window.kit.space(card); }
    }, wait);
    return { p, asked, errors, done: () => c.close() };
  };
  const marks = (p) => p.evaluate(() => ({ backs: document.querySelectorAll('.f-back, .f-on').length, signs: [...document.querySelectorAll('.btn svg')].filter((s) => s.hasAttribute('style')).length, playing: document.getAnimations().filter((a) => a.effect?.getKeyframes().some((k) => k.scale || k.translate)).length }));
  const clear = (m) => !m.backs && !m.signs && !m.playing, say = JSON.stringify;

  // Reasons to rest: the kit isn't even asked for, and the page is the one from before.
  for (const [why, ctx] of [['Reduce Motion', { reducedMotion: 'reduce' }], ['the simple view', { simple: true }]]) for (const url of ['', 'guide.html']) {
    const t = await open(url, { ...ctx, wait: false }); await t.p.waitForTimeout(500);
    await t.p.mouse.move(100, 200); await t.p.mouse.move(180, 210); await t.p.waitForTimeout(200);
    const m = await marks(t.p);
    is(!t.asked.length && clear(m) && !(await t.p.evaluate(() => document.documentElement.classList.contains('feel'))), `${name} ${url || 'home'}: nothing with ${why}`, say([t.asked, m]));
    await t.done();
  }

  const t = await open('guide.html'), { p } = t;
  is(t.asked.length === 2, `${name}: the kit and its use are asked for once`, say(t.asked));
  // The figures.
  const got = await p.evaluate(() => ({ springs: kit.SPRINGS, limits: kit.LIMITS, curves: Object.fromEntries(Object.keys(kit.SPRINGS).map((n) => [n, Array.from({ length: 21 }, (_, i) => kit.spring(n, kit.SPRINGS[n][2] * i / 20))])) }));
  is(Object.keys(got.springs).join() === Object.keys(want.springs).join() && Object.entries(want.springs).every(([n, s]) => [s.duration, s.bounce, s.rest].join() === got.springs[n].join()), `${name}: the springs of feel.json`);
  is(Object.entries(got.limits).every(([k, v]) => say(v) === say(want.limits[k])), `${name}: the limits of feel.json`);
  for (const n of ['press', 'pop', 'glide']) { const list = css.match(new RegExp(`--spring-${n}: linear\\(([^)]+)\\)`))[1].split(',').map(Number); is(list.length === 21 && list.slice(0, 20).every((v, i) => Math.abs(v - got.curves[n][i]) < .0011), `${name}: --spring-${n} is that spring`); }
  is(got.curves.calm.every((v) => v <= 1), `${name}: calm never goes past its goal`);

  // Depth, and sleep.
  await p.waitForTimeout(500);
  const words = () => p.evaluate(() => [...document.querySelectorAll('.try, .try h3, .try p')].map((n) => Object.values(n.getBoundingClientRect().toJSON())).join('|'));
  const before = await words(), quietAt = await p.evaluate(() => kit.pictures());
  is(quietAt === 0 && clear(await marks(p)), `${name}: no picture asked for before the pointer comes`, String(quietAt));
  const card = await p.locator('.try').boundingBox();
  await p.mouse.move(card.x + 20, card.y + 15, { steps: 4 }); await p.waitForTimeout(1000);
  const left = await p.evaluate(() => ({ t: document.querySelector('.f-back')?.style.transform, n: kit.pictures() }));
  is(/rotateX\([\d.]+deg\) rotateY\(-[\d.]+deg\)/.test(left.t ?? ''), `${name}: the plate leans to the upper left`, left.t);
  is(await words() === before, `${name}: the words and the card stand still`, `${before} / ${await words()}`);
  if (shots) await p.screenshot({ path: `${shots}/${name}-left.png`, clip: { x: 20, y: 80, width: 460, height: 240 } });
  await p.waitForTimeout(1000);
  is(await p.evaluate(() => kit.pictures()) === left.n, `${name}: a pointer at rest costs nothing`);
  await p.mouse.move(card.x + card.width - 15, card.y + card.height - 10, { steps: 4 }); await p.waitForTimeout(700);
  is(await words() === before && /rotateX\(-[\d.]+deg\) rotateY\([\d.]+deg\)/.test(await p.evaluate(() => document.querySelector('.f-back').style.transform)), `${name}: and to the lower right`);
  if (shots) await p.screenshot({ path: `${shots}/${name}-right.png`, clip: { x: 20, y: 80, width: 460, height: 240 } });
  await p.mouse.move(900, 600); await p.waitForTimeout(1000);
  const away = await p.evaluate(() => kit.pictures()); await p.waitForTimeout(600);
  is(clear(await marks(p)) && await p.evaluate(() => kit.pictures()) === away, `${name}: nothing is left when it has gone`, say(await marks(p)));
  if (shots) await p.screenshot({ path: `${shots}/${name}-rest.png`, clip: { x: 20, y: 80, width: 460, height: 240 } });

  // The keyboard raises the card too, with the light in the middle.
  await p.evaluate(() => { document.querySelector('.skip')?.focus(); }); await p.keyboard.press('Tab');
  await p.waitForTimeout(800); await p.evaluate(() => document.querySelector('.try').focus()); await p.waitForTimeout(700);
  is(await p.evaluate(() => /rotateX\(-?0(\.0+)?deg\) rotateY\(-?0(\.0+)?deg\)/.test(document.querySelector('.f-back')?.style.transform ?? '')), `${name}: focus raises the card without a turn`, await p.evaluate(() => JSON.stringify([document.activeElement.className, document.activeElement.matches(':focus-visible'), kit.level(), document.querySelector('.f-back')?.style.transform])));
  await p.evaluate(() => document.activeElement.blur()); await p.waitForTimeout(700); is(clear(await marks(p)), `${name}: and lets it down`);

  // A press: the click comes first, the box stays, all is over soon.
  await p.evaluate(() => { window.log = []; const b = document.querySelector('.site-head .btn-primary, .btn-primary'); b.id = 'press'; b.addEventListener('click', (e) => { e.preventDefault(); log.push(['click', kit.pictures()]); }); });
  const btn = p.locator('#press'), box = say(await btn.boundingBox());
  await btn.hover(); await p.waitForTimeout(700); await p.mouse.down(); await p.waitForTimeout(120);
  const held = await p.evaluate(() => [getComputedStyle(document.querySelector('#press'), '::before').scale, getComputedStyle(document.querySelector('#press svg')).scale, getComputedStyle(document.querySelector('#press'), '::before').transform]);
  is(held[0].startsWith('1.03') && held[1] === '1.1 0.88' && held[2] === 'none', `${name}: plate and sign give way`, say(held));
  is(say(await btn.boundingBox()) === box, `${name}: the button's own box does not`);
  await p.mouse.up();
  is(await p.evaluate(() => log.length) === 1, `${name}: the click is there at once`);
  const least = await p.evaluate(async () => { let m = 9; for (const end = performance.now() + 420; performance.now() < end;) { await new Promise(requestAnimationFrame); m = Math.min(m, parseFloat(getComputedStyle(document.querySelector('#press'), '::before').scale) || 1); } return m; });
  is(least >= .9999, `${name}: the plate never gets smaller than its words`, String(least));
  await p.waitForTimeout(200); is((await marks(p)).playing === 0, `${name}: 600 ms after the press nothing plays`, say(await marks(p)));
  await btn.focus(); await p.keyboard.press('Enter'); is(await p.evaluate(() => log.length) === 2, `${name}: Enter works as ever`);
  await p.mouse.move(900, 600); await p.waitForTimeout(900);

  // The gate.
  is(await p.evaluate(() => kit.level()) === 2, `${name}: full when nothing speaks against it`);
  is(await p.evaluate(() => { document.dispatchEvent(new Event('input')); return kit.level(); }) === 1, `${name}: no depth while typing`);
  await p.waitForTimeout(700); is(await p.evaluate(() => kit.level()) === 1, `${name}: still none a moment later`);
  await p.waitForTimeout(900); is(await p.evaluate(() => kit.level()) === 2, `${name}: then again`);
  await p.mouse.move(card.x + 30, card.y + 20); await p.waitForTimeout(80);
  is(clear(await p.evaluate(() => { kit.still(); return { backs: document.querySelectorAll('.f-back, .f-on').length, signs: 0, playing: document.getAnimations().filter((a) => a.effect.getKeyframes().some((k) => k.scale)).length }; })), `${name}: still() leaves nothing`);
  await p.mouse.move(card.x + 60, card.y + 30); await p.waitForTimeout(80);
  await p.emulateMedia({ reducedMotion: 'reduce' }); await p.waitForTimeout(100); await p.mouse.move(card.x + 90, card.y + 40); await p.waitForTimeout(100);
  is(clear(await marks(p)) && await p.evaluate(() => kit.level()) === 0, `${name}: Reduce Motion switched on later ends it at once`);
  await p.evaluate(() => kit.force(2)); is(await p.evaluate(() => kit.level()) === 0, `${name}: and a test cannot force it`);
  is(!t.errors.length, `${name}: no errors`, t.errors.join());
  await t.done();

  // What the home page does with the kit: cards, the last picture, the drop and the gliding plate.
  const h = await open(''), q = h.p, show = async (sel) => { await q.evaluate((s) => { document.querySelector('#probe')?.remove(); document.querySelector(s).scrollIntoView({ behavior: 'instant', block: 'center' }); }, sel); await q.waitForTimeout(700); return q.locator(sel).boundingBox(); };
  await q.waitForFunction(() => !document.querySelector('#lab').hidden);
  for (const sel of ['.more dl > div:nth-child(2)', '.steps > li:nth-child(1)', '.oc-nums > div:nth-child(4)']) {
    const r = await show(sel), rects = () => q.evaluate((s) => [...document.querySelectorAll(`${s}, ${s} *`)].filter((n) => !n.closest('.f-back')).map((n) => { const b = n.getBoundingClientRect(); return [b.x, b.y, b.width, b.height].map((v) => v.toFixed(1)).join(); }).join('|'), sel);
    const was = await rects(); await q.mouse.move(r.x + 12, r.y + 8, { steps: 3 }); await q.waitForTimeout(600);
    is(await q.evaluate((s) => !!document.querySelector(s).querySelector('.f-back'), sel) && await rects() === was, `${name}: ${sel} leans and its words stand still`);
  }
  // The plate is as large as its card, no edge of it goes far, and the card's own shadow makes no second edge.
  const plateAt = (page, sel) => page.evaluate((s) => { const c = document.querySelector(s), b = c.querySelector('.f-back'); if (!b) return null; const r = c.getBoundingClientRect(), t = b.getBoundingClientRect(); return { size: [b.offsetWidth - c.offsetWidth, b.offsetHeight - c.offsetHeight], far: Math.max(...['left', 'right', 'top', 'bottom'].map((k) => Math.abs(r[k] - t[k]))), shadow: getComputedStyle(c).boxShadow, own: getComputedStyle(b.firstChild).boxShadow }; }, sel);
  const fits = async (page, sel, where) => {
    await page.evaluate((s) => document.querySelector(s).scrollIntoView({ behavior: 'instant', block: 'center' }), sel); await page.waitForTimeout(700);
    const r = await page.locator(sel).first().boundingBox();
    for (const [fx, fy] of [[.03, .06], [.97, .06], [.97, .94]]) {
      await page.mouse.move(r.x + r.width * fx - 2, r.y + r.height * fy); await page.mouse.move(r.x + r.width * fx, r.y + r.height * fy); await page.waitForTimeout(600);
      const b = await plateAt(page, sel);
      is(b && !b.size[0] && !b.size[1], `${name}: ${where} ${sel}: the plate has the size of the card`, say(b));
      is(b?.far <= 4.5 && b.far > .5, `${name}: ${where} ${sel}: no edge goes further than about 4 px`, say(b));
      is(b?.shadow === 'none' && b.own !== 'none', `${name}: ${where} ${sel}: one shadow, on the plate`, say(b));
    }
    await page.mouse.move(2, 2);
  };
  const types = ['.more dl > div', '.steps > li', '.oc-nums > div'];
  for (const sel of types) await fits(q, sel, 'home');
  const g = await open('guide.html'); await g.p.evaluate(() => document.querySelector('#probe').remove());
  is(await g.p.evaluate(async (known) => { const list = (await (await fetch('./assets/js/look.js')).text()).match(/\$\$\('([^']+)'\)\.forEach\(\(c\) => space\(c\)\)/)[1].split(', '); return list.join() === known.join(); }, [...types, '.guide .card']), `${name}: every kind of card is tried here`);
  await fits(g.p, '.guide .card', 'guide'); await g.done();
  await q.setViewportSize({ width: 800, height: 800 }); for (const sel of types) await fits(q, sel, '800 px'); await q.setViewportSize({ width: 1280, height: 800 });

  // A button inside a card: the plate stays, and only the button's sign leans.
  await show('.steps > li:nth-child(1)');
  const step = '.steps > li:nth-child(1)', over = async (sel) => { const r = await q.locator(sel).first().boundingBox(); await q.mouse.move(r.x + r.width * .7, r.y + r.height * .5); };
  await over(`${step} h3`); await q.waitForTimeout(500);
  await q.evaluate((s) => { window.plate = document.querySelector(s).querySelector('.f-back'); }, step);
  await over(`${step} .btn`); await q.waitForTimeout(600);
  is(await q.evaluate((s) => !!window.plate && document.querySelector(s).querySelector('.f-back') === window.plate && window.plate.style.getPropertyValue('--up') === '1', step), `${name}: the plate stays when the pointer reaches the card's button`);
  await show('.last'); await over('.last .btn'); await q.waitForTimeout(600);
  is(await q.evaluate(() => [...document.querySelectorAll('.last .layer')].every((n) => n.style.translate) && !!document.querySelector('.last .btn svg').style.translate), `${name}: the last picture stays parted over its button, whose sign leans`);
  await q.mouse.move(2, 2); await q.waitForTimeout(800);

  // The keyboard: the card around the control rises, also after the page has scrolled to it, and comes down again.
  await q.evaluate((s) => { scrollTo({ top: 0, behavior: 'instant' }); const a = [...document.querySelectorAll('a[href], button, input, summary, [tabindex="0"]')].filter((n) => n.checkVisibility()), i = a.indexOf(document.querySelector(`${s} .btn`)); a[i - 1].focus({ preventScroll: true }); }, step);
  await q.keyboard.press(name === 'webkit' ? 'Alt+Tab' : 'Tab'); await q.waitForTimeout(2200);
  const raised = await q.evaluate((s) => [document.activeElement.matches(`${s} .btn`), document.querySelector(s).querySelector('.f-back')?.style.transform ?? ''], step);
  is(raised[0] && /rotateX\(-?0(\.0+)?deg\) rotateY\(-?0(\.0+)?deg\)/.test(raised[1]), `${name}: Tab to the button raises its card, light in the middle`, say(raised));
  const idle = () => q.evaluate(async () => (await import('./assets/js/feel.js')).pictures()), one = await idle(); await q.waitForTimeout(500);
  is(await idle() === one, `${name}: and then nothing is drawn`);
  await q.evaluate(() => document.activeElement.blur()); await q.waitForTimeout(700); is(clear(await marks(q)), `${name}: and focus gone lets it down`, say(await marks(q)));
  const end = await show('.last'); await q.mouse.move(end.x + 30, end.y + end.height - 20, { steps: 3 }); await q.waitForTimeout(700);
  const layers = () => q.evaluate(() => [...document.querySelectorAll('.last .layer')].map((n) => parseFloat(n.style.translate) || 0));
  const parted = await layers(); is(parted.length === 3 && parted[0] > 1 && parted[1] > parted[0] && parted[2] > parted[1] && parted[2] <= 10, `${name}: the last picture parts against the pointer, 10 px at most`, parted.join());
  await q.evaluate(() => document.documentElement.dispatchEvent(new PointerEvent('pointerleave'))); await q.waitForTimeout(800);
  is(await q.evaluate(() => [...document.querySelectorAll('.last .layer')].every((n) => !n.hasAttribute('style'))), `${name}: and closes again`);
  const s = await show('#level'), y = s.y + s.height / 2, x = (f) => s.x + 7 + (s.width - 14) * f, drop = () => q.evaluate(() => { const d = document.querySelector('.drop'), b = d.getBoundingClientRect(); return { on: getComputedStyle(d).opacity === '1', says: d.textContent, out: document.querySelector('#level-out').textContent, mid: b.x + b.width / 2, foot: b.bottom, top: b.top, hidden: d.getAttribute('aria-hidden') }; });
  is(!(await drop()).on, `${name}: no drop while nobody holds the slider`);
  await q.mouse.move(x(1 / 3), y); await q.mouse.down(); await q.mouse.move(x(.98), y, { steps: 4 }); await q.waitForTimeout(700);
  const d1 = await drop(), big = await q.locator('#level-out').boundingBox(); is(d1.on && d1.says === 'Off' && d1.out === 'Off' && Math.abs(d1.mid - x(1)) < 1.5 && d1.foot < y - 10 && d1.hidden === 'true', `${name}: the drop shows the chosen setting above the thumb`, say(d1));
  is(d1.top > big.y + big.height - 6, `${name}: and leaves the figure free`, say([d1, big]));
  await q.mouse.up(); await q.waitForTimeout(300); is(!(await drop()).on, `${name}: and goes with the hand`);
  await q.locator('#workloads label').nth(2).click(); await q.waitForTimeout(40);
  is(await q.evaluate(() => document.querySelector('[value=llm]').checked && /tokens/.test(document.querySelector('#bars').textContent)), `${name}: the choice is there before its plate has arrived`);
  await q.waitForTimeout(600); is((await marks(q)).playing === 0, `${name}: then the plate rests`);
  await q.locator('[value=llm]').focus(); await q.keyboard.press('ArrowLeft'); is(await q.evaluate(() => document.querySelector('[value=cpu]').checked), `${name}: arrow keys choose as ever`);
  is(!h.errors.length, `${name}: no errors on the home page`, h.errors.join()); await h.done();

  const strong = await open('guide.html', { contrast: 'more' });
  await strong.p.mouse.move(card.x + 20, card.y + 15); await strong.p.mouse.move(card.x + 40, card.y + 25); await strong.p.waitForTimeout(200);
  is(await strong.p.evaluate(() => kit.level()) === 1 && clear(await marks(strong.p)), `${name}: more contrast, no depth`); await strong.done();

  // More contrast and forced colours: a plain border that can be seen, no rim or shadow, and the words where they were. Measured in the picture.
  const PLATES = ['.lab', '.tip', '.more dl > div', '.steps > li', '.oc-nums > div'];
  const places = (page) => page.evaluate((list) => list.map((s) => { const c = document.querySelector(s), a = c.getBoundingClientRect(), k = c.firstElementChild.getBoundingClientRect(); return [k.x - a.x, k.y - a.y, a.width].map((v) => v.toFixed(1)).join(); }).join('|'), PLATES);
  const usual = {}; for (const w of [1280, 390]) { const u = await open('', { viewport: { width: w, height: 800 } }); await u.p.waitForFunction(() => !document.querySelector('#lab').hidden); usual[w] = await places(u.p); await u.done(); }
  // Contrast between two points of a picture of the page, given from the corner of the box.
  const ratio = async (page, box, a, b) => {
    const png = (await page.screenshot({ clip: box })).toString('base64');
    return page.evaluate(async ([png, pts]) => {
      const img = new Image(); img.src = `data:image/png;base64,${png}`; await img.decode();
      const c = document.createElement('canvas'); c.width = img.width; c.height = img.height; const x = c.getContext('2d'); x.drawImage(img, 0, 0);
      const l = pts.map(([px, py]) => { const [r, g, b] = [...x.getImageData(px, py, 1, 1).data].slice(0, 3).map((v) => (v /= 255, v <= .04045 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4)); return .2126 * r + .7152 * g + .0722 * b; });
      return (Math.max(...l) + .05) / (Math.min(...l) + .05);
    }, [png, [a, b]]);
  };
  for (const [mode, ctx] of [['more contrast', { contrast: 'more' }], ['forced colours', { forcedColors: 'active' }], ['forced dark colours', { forcedColors: 'active', colorScheme: 'dark' }]]) {
    const forced = mode !== 'more contrast';
    if (forced && !await (async () => { const c = await browser.newContext(ctx), x = await c.newPage(), yes = await x.evaluate(() => matchMedia('(forced-colors: active)').matches); await c.close(); return yes; })()) { console.log(`  (${name} has no ${mode})`); continue; }
    for (const w of [1280, 390]) {
      const m = await open('', { ...ctx, viewport: { width: w, height: 800 } }); await m.p.waitForFunction(() => !document.querySelector('#lab').hidden);
      await m.p.evaluate(() => document.querySelector('#probe').remove());
      is(await places(m.p) === usual[w], `${name}: ${mode}, ${w} px: the words stay where they were`, `${usual[w]} / ${await places(m.p)}`);
      for (const sel of PLATES) {
        await m.p.evaluate((s) => document.querySelector(s).scrollIntoView({ behavior: 'instant', block: 'start' }), sel); await m.p.evaluate(() => scrollBy({ top: -120, behavior: 'instant' })); await m.p.waitForTimeout(150);
        const look = await m.p.evaluate((s) => { const c = getComputedStyle(document.querySelector(s)); return [c.borderTopWidth, c.borderTopStyle, c.boxShadow]; }, sel), r = await m.p.locator(sel).first().boundingBox();
        is(look.join() === '1px,solid,none', `${name}: ${mode}, ${w} px: ${sel} has a plain border and no shadow`, say(look));
        const box = { x: Math.round(r.x) - 4, y: Math.round(r.y) + 40, width: 12, height: 12 }, seen = Math.max(...await Promise.all([3, 4, 5].map((x) => ratio(m.p, box, [0, 6], [x, 6]))));
        is(seen >= 3, `${name}: ${mode}, ${w} px: the edge of ${sel} can be seen`, seen.toFixed(2));
      }
      if (forced) {
        const at = async (sel) => { await m.p.evaluate((s) => document.querySelector(s).scrollIntoView({ behavior: 'instant', block: 'center' }), sel); await m.p.waitForTimeout(150); return m.p.locator(sel).first().boundingBox(); };
        const s = await at('#level'), box = { x: Math.round(s.x), y: Math.round(s.y), width: Math.floor(s.width), height: 44 }, thumb = Math.round(7 + (s.width - 14) / 3);
        is(await ratio(m.p, box, [30, 5], [30, 22]) >= 3, `${name}: ${mode}: the slider's track can be seen`); is(await ratio(m.p, box, [30, 5], [thumb, 14]) >= 3, `${name}: ${mode}: and its thumb`);
        const b = await at('.row.now b'), bar = { x: Math.round(b.x), y: Math.round(b.y) - 4, width: Math.round(b.width), height: 20 };
        is(Math.max(...await Promise.all([3, 4, 5].map((y) => ratio(m.p, bar, [20, 1], [20, y])))) >= 3, `${name}: ${mode}: and the outline of the bars`);
        await m.p.focus('#level'); await m.p.keyboard.press('ArrowRight'); await m.p.keyboard.press('ArrowLeft'); is(await m.p.evaluate(() => { const c = getComputedStyle(document.querySelector('#level')); return c.outlineStyle === 'solid' && parseFloat(c.outlineWidth) === 3; }), `${name}: ${mode}: and the focus ring`);
      }
      if (shots) for (const sel of ['#lab', '.steps']) { await m.p.locator(sel).scrollIntoViewIfNeeded(); await m.p.locator(sel).screenshot({ path: `${shots}/${name}-${mode.replaceAll(' ', '-')}-${w}-${sel.slice(1)}.png` }); }
      await m.done();
    }
    const c = await open('guide.html', ctx); is(await c.p.evaluate(() => { const s = getComputedStyle(document.querySelector('.guide .card')); return [s.borderTopWidth, s.borderTopStyle, s.boxShadow, s.paddingLeft].join(); }) === '1px,solid,none,23px', `${name}: ${mode}: the guide's cards too`); await c.done();
  }
  // The table of the sustained load fits a phone, with every figure named.
  for (const w of [390, 320]) {
    const f = await open('guide.html', { viewport: { width: w, height: 800 } });
    const r = await f.p.evaluate(() => { const t = document.querySelector('#oc-table'), box = t.parentElement; return { cut: box.scrollWidth - box.clientWidth, cells: [...t.querySelectorAll('td')].every((c) => c.scrollWidth <= c.clientWidth && c.getBoundingClientRect().right <= innerWidth), named: [...t.querySelectorAll('td')].map((c) => c.dataset.label).join() }; });
    is(r.cut <= 0 && r.cells && r.named === Array(4).fill('Normal,Sustained, full fans').join(), `${name}: the sustained-load table fits ${w} px`, say(r)); await f.done();
  }
  await browser.close();
}
server.close();
console.log(`${passed} passed, ${failed} failed (kit ${weight} bytes compressed)`);
process.exit(failed ? 1 : 0);
