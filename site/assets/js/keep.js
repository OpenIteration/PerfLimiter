/* "Keep the speed you need": which of the measured settings used the least chip power and still kept the speed asked for.
   The rule is the app's own (Sources/PerfLimiterCore/RunComparison.swift) and runs the same cases (web/keep.test.mjs).
   The rows are the ones printed in the page, so there is nothing to load and the choice can't differ from the table.
   Nothing between two rows is ever guessed, and nothing here can reach a Mac. */
import { $, $$, num } from './lib.js';

/* ---- choosing ---- */

/* The exact decimal value of a figure, so that a speed of exactly 95% passes a minimum of 95%. */
const exact = (n) => {
  const m = /^(\d+)(?:\.(\d{1,12}))?$/.exec(String(n));
  if (!m || !Number.isFinite(Number(n))) throw new RangeError(`not a usable figure: ${n}`);
  return BigInt(m[1] + (m[2] ?? '').padEnd(12, '0'));
};
const enough = (value, whole, percent) => exact(value) * 100n >= exact(whole) * BigInt(percent);

/* rows: { target: null (limits off) or 0 to 100, runs, generation, prompt, chip }. goal: { generation, prompt: percent or null }.
   The lowest chip power that meets the goal. Equal power goes to limits off, then to the least restrictive target. */
export function choose(rows, goal) {
  const order = [...rows].sort((a, b) => (b.target ?? Infinity) - (a.target ?? Infinity)), base = order[0];
  if (base?.target !== null || order.filter((r) => r.target === null).length !== 1) throw new RangeError('one row with limits off is needed');
  const judged = order.map((r) => ({ ...r, fast: enough(r.generation, base.generation, goal.generation), reads: goal.prompt === null || enough(r.prompt, base.prompt, goal.prompt),
    generationKept: r.generation / base.generation, promptKept: r.prompt / base.prompt, power: r.chip / base.chip }));
  let best = judged[0];
  for (const r of judged) if (r.fast && r.reads && exact(r.chip) < exact(best.chip)) best = r;
  for (const r of judged) r.reason = r === best ? 'chosen' : !r.fast && !r.reads ? 'both' : !r.fast ? 'generation' : !r.reads ? 'prompt' : exact(r.chip) === exact(best.chip) ? 'same' : 'more';
  return { goal, rows: judged, base: judged[0], chosen: best, onlyBase: judged.every((r) => r.target === null || !r.fast || !r.reads) };
}

/* ---- words ---- */

export const name = (target) => (target === null ? 'Limits off' : `GPU ${target}%`);
/* Rounded only here. Where one digit would hide a miss (94.96% at a minimum of 95%), more are shown. */
export function kept(ratio, minimum = null, met = true) {
  let text = '';
  for (let digits = 1; digits <= 5; digits++) { text = (ratio * 100).toFixed(digits); if (minimum === null || (Number(text) >= minimum) === met) break; }
  return `${text}%`;
}
const parts = (r, goal) => [kept(r.generationKept, goal.generation, r.fast), kept(r.promptKept, goal.prompt, r.reads)];

export function words(c) {
  const { goal, chosen, base } = c, [generation, prompt] = parts(chosen, goal);
  const reasons = { chosen: c.onlyBase ? 'The only one that meets your goal' : 'Lowest chip power that meets your goal', more: 'Meets your goal, more chip power', same: 'Meets your goal, same chip power, tighter limit',
    generation: 'Generation too slow', prompt: 'Long prompts too slow', both: 'Both too slow' };
  const cost = chosen.target === null
    ? (c.onlyBase ? 'No measured GPU target kept the speed you asked for.' : 'The GPU targets that kept the speed used no less chip power.')
    : `${num(chosen.chip, 1)} W instead of ${num(base.chip, 1)} W. Generation kept ${generation} of its speed, long prompts ${prompt}.`;
  // The next setting down is the one a visitor would ask about: it used less power and was still not chosen.
  const next = c.rows.filter((r) => exact(r.chip) < exact(chosen.chip)).sort((a, b) => b.chip - a.chip)[0];
  let why = 'No measured setting used less chip power.';
  if (next) {
    const [g, p] = parts(next, goal), missed = [...(next.fast ? [] : [[`${g} of generation speed`, goal.generation]]), ...(next.reads ? [] : [[`${p} of long-prompt speed`, goal.prompt]])];
    why = `Why not ${name(next.target)}? It used ${num(next.chip, 1)} W, but kept only ${missed.map((m) => m[0]).join(' and ')}. You asked for ${missed.map((m) => `${m[1]}%`).join(' and ')}.`;
  }
  return {
    next, goal: `Goal: at least ${goal.generation}% of generation speed${goal.prompt === null ? '' : ` and ${goal.prompt}% of long-prompt speed`}.`,
    headline: chosen.target === null ? 'Keep current defaults for this goal.' : `${name(chosen.target)} used the least chip power that met your goal.`,
    cost, why, reason: (r) => reasons[r.reason], parts: (r) => parts(r, goal),
  };
}

/* ---- the goal in the address: ?keep=95&prompts=85 ---- */

export const START = { generation: 95, prompt: null }, PROMPT = 85, RANGE = { generation: [50, 100], prompt: [30, 100] };
const whole = (text, [low, high]) => (/^\d{1,3}$/.test(text ?? '') && Number(text) >= low && Number(text) <= high ? Number(text) : null);
export function readGoal(search) {
  const q = new URLSearchParams(search), generation = whole(q.get('keep'), RANGE.generation);
  return generation === null ? { ...START } : { generation, prompt: whole(q.get('prompts'), RANGE.prompt) };
}
export function writeGoal(search, goal) {
  const q = new URLSearchParams(search); q.set('keep', goal.generation);
  if (goal.prompt === null) q.delete('prompts'); else q.set('prompts', goal.prompt);
  return `?${q}`;
}

/* ---- the page ---- */

export const readRows = (list) => list.map(({ dataset: d }) => ({ target: d.target === 'off' ? null : Number(d.target), runs: Number(d.runs), generation: Number(d.generation), prompt: Number(d.prompt), chip: Number(d.chip) }));

export function initKeep() {
  const box = $('#keep-speed'); if (!box) return;
  const at = (id) => $(`#keep-${id}`), lines = $$('#keep-table tbody tr'), rows = readRows(lines);
  const speed = at('generation'), prompt = at('prompt'), guard = at('guard'), split = at('split'), divider = at('divider');
  const say = (node, text) => { if (node.textContent !== text) node.textContent = text; };
  let goal = readGoal(location.search), last = goal.prompt ?? PROMPT;

  function slide(input, value, off) {
    const [low, high] = [Number(input.min), Number(input.max)];
    input.value = String(value); input.style.setProperty('--fill', `${((value - low) / (high - low)) * 100}%`);
    for (const b of $$(`[data-nudge="${input.id}"]`, box)) b.setAttribute('aria-disabled', String(off || (b.dataset.by < 0 ? value <= low : value >= high)));
  }

  function draw() {
    const c = choose(rows, goal), w = words(c), free = c.chosen.target === null, chosen = name(c.chosen.target);
    // With limits off chosen, the left half shows the target the reason is about. Two equal halves would show nothing.
    const shown = free && w.next ? w.next : c.chosen, [g, p] = w.parts(shown);
    slide(speed, goal.generation, false); slide(prompt, last, goal.prompt === null);
    prompt.disabled = goal.prompt === null; guard.checked = goal.prompt !== null; at('floor').classList.toggle('idle', goal.prompt === null);
    say(at('generation-out'), `${goal.generation}%`); say(at('prompt-out'), goal.prompt === null ? 'Off' : `${goal.prompt}%`);
    speed.setAttribute('aria-valuetext', `${goal.generation} percent. Chosen: ${chosen}`); prompt.setAttribute('aria-valuetext', `${last} percent. Chosen: ${chosen}`);
    say(at('goal'), w.goal); say(at('headline'), w.headline); say(at('cost'), w.cost); say(at('why'), w.why);

    // The split picture: that setting on the left of the line, limits off on the right.
    split.classList.toggle('other', shown !== c.chosen); say(at('side'), shown === c.chosen ? chosen : `${name(shown.target)}, not chosen`);
    [['generation', shown.generationKept, goal.generation, num(shown.generation, 1), g, shown.fast], ['prompt', shown.promptKept, goal.prompt, num(shown.prompt), p, shown.reads], ['chip', shown.power, null, num(shown.chip, 1), kept(shown.power), true]].forEach(([key, ratio, floor, figure, share, met]) => {
      const lane = $(`[data-lane="${key}"]`, split), line = $('.least', lane);
      $('.k-now g', lane).style.transform = `translateY(${(100 - ratio * 100).toFixed(2)}px)`; say($('.k-now b', lane), figure); say($('.k-now .k-fig span', lane), share); lane.classList.toggle('short', !met);
      if (!line) return;
      line.toggleAttribute('hidden', floor === null); if (floor !== null) for (const k of ['y1', 'y2']) line.setAttribute(k, String(100 - floor));
      say($('.asked', lane), floor === null ? 'No minimum' : `At least ${floor}%`);
    });
    where();

    lines.forEach((line) => {
      const r = c.rows.find((x) => name(x.target) === name(line.dataset.target === 'off' ? null : Number(line.dataset.target))), [g, p] = w.parts(r);
      line.classList.toggle('chosen', r === c.chosen); line.classList.toggle('free', r.target === null);
      say($('[data-kept="generation"]', line), g); say($('[data-kept="prompt"]', line), p);
      $('[data-cell="generation"]', line).classList.toggle('misses', !r.fast); $('[data-cell="prompt"]', line).classList.toggle('misses', !r.reads);
      for (const [key, floor] of [['generation', goal.generation], ['prompt', goal.prompt]]) { const mark = $(`[data-cell="${key}"] .least`, line); mark.toggleAttribute('hidden', floor === null); if (floor !== null) for (const k of ['x1', 'x2']) mark.setAttribute(k, String(floor)); }
      say($('[data-reason]', line), w.reason(r));
    });
    at('reset').setAttribute('aria-disabled', String(goal.generation === START.generation && goal.prompt === START.prompt));
  }

  function where() {
    split.style.setProperty('--at', `${divider.value}%`);
    divider.setAttribute('aria-valuetext', `${divider.value} percent ${at('side').textContent}, ${100 - divider.value} percent limits off`);
  }

  const set = (next) => { goal = next; if (goal.prompt !== null) last = goal.prompt; draw(); };
  // The old entry's place in the tour goes with its address, or Back would lead there and not here.
  // Once a choice is made, not at every step of a drag: browsers count how often an address changes.
  const address = () => { try { history.replaceState(null, '', `${writeGoal(location.search, goal)}#keep-speed`); } catch { /* opened from a file */ } };

  speed.addEventListener('input', () => set({ ...goal, generation: Number(speed.value) }));
  prompt.addEventListener('input', () => set({ ...goal, prompt: Number(prompt.value) }));
  guard.addEventListener('change', () => { set({ ...goal, prompt: guard.checked ? last : null }); address(); });
  for (const input of [speed, prompt]) input.addEventListener('change', address);
  $$('[data-nudge]', box).forEach((b) => b.addEventListener('click', () => {
    if (b.getAttribute('aria-disabled') === 'true') return;
    const input = $(`#${b.dataset.nudge}`); input.value = String(Number(input.value) + Number(b.dataset.by)); for (const type of ['input', 'change']) input.dispatchEvent(new Event(type, { bubbles: true }));
  }));
  at('reset').addEventListener('click', () => { if (at('reset').getAttribute('aria-disabled') === 'true') return; last = PROMPT; set({ ...START }); address(); });
  divider.addEventListener('input', where);

  draw();
  $$('[hidden][data-live]', box).forEach((n) => { n.hidden = false; });
}
