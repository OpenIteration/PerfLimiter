/* What the pages do with the kit (feel.js): which cards lean, which parts pop, and the drop above the slider. web/README.md, “Movement”. */
import { $, $$, el, quiet } from './lib.js';
import { space, run, level } from './feel.js';

const root = document.documentElement, soft = () => root.classList.toggle('soft', !quiet());
soft(); addEventListener('viewchange', soft);
$$('.more dl > div, .steps > li, .oc-nums > div, .guide .card').forEach((c) => space(c));
$$('.last').forEach((r) => space(r, 'room'));

/* The chosen plate glides from the choice before. */
let was = null;
const note = (e) => { const s = e.target.closest?.('.seg'); if (s) was = $(':checked', s); };
for (const t of ['pointerdown', 'keydown']) document.addEventListener(t, note, { passive: true, capture: true });
document.addEventListener('change', (e) => {
  const now = e.target, sign = now.nextElementSibling, before = { pseudoElement: '::before' };
  if (now.type !== 'radio' || !sign) return;
  if (now.closest('.chips')) run(sign, 'pop', 'scale', (v) => .8 + .2 * v, before);
  else if (was && was !== now && was.name === now.name) {
    const far = was.getBoundingClientRect().left - now.getBoundingClientRect().left;
    run(sign, 'glide', 'translate', (v) => `${far * (1 - v)}px`, before);
  }
  was = now;
});

/* Round signs and the plus of folding text answer the click. The page has already done what was asked. */
document.addEventListener('click', (e) => {
  const at = (q) => e.target.closest?.(q), sign = at('.watch, .big-play, .reel-play')?.querySelector('i') ?? at('.round')?.querySelector('svg'), fold = at('.folds summary, .figures summary, .transcript summary');
  if (sign) run(sign, 'press', 'scale', (v) => 1.08 - .08 * v);
  if (fold) run(fold, 'pop', 'rotate', (v) => `${90 * (v - 1)}deg`, { pseudoElement: '::after' });
});

/* The drop: the setting under the finger, held above the thumb and leaning against the way it goes. */
const slider = $('#level');
if (slider) {
  const words = el('span'), skin = el('i'), drop = el('span', { class: 'drop', 'aria-hidden': 'true' }, skin, words);
  slider.after(drop);
  const put = () => {
    words.textContent = $('#level-out').textContent;
    const x = slider.offsetLeft + 7 + (slider.offsetWidth - 14) * slider.value / slider.max;
    drop.style.translate = `${x}px ${slider.offsetTop - 35}px`;
    return x;
  };
  const hide = () => drop.classList.remove('on');
  slider.addEventListener('pointerdown', () => { if (!level()) return; put(); drop.classList.add('on'); run(skin, 'pop', 'scale', (v) => .8 + .2 * v); });
  for (const t of ['pointerup', 'pointercancel', 'blur']) addEventListener(t, hide);
  document.addEventListener('input', (e) => {     // after the example has set its figure
    if (e.target !== slider || !drop.classList.contains('on')) return;
    if (!level()) return hide();
    const y = slider.offsetTop - 35, from = parseFloat(getComputedStyle(drop).translate) || 0, to = put();
    if (from === to) return;
    run(drop, 'glide', 'translate', (v) => `${from + (to - from) * v}px ${y}px`);
    run(skin, 'lean', 'rotate', (v) => `${(from < to ? -9 : 9) * (1 - v)}deg`);
  });
}
