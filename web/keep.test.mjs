// "Keep the speed you need" (site/assets/js/keep.js), without a browser: the cases every app shares, the words, and what the page prints for a visitor without scripts.
// Usage: node web/keep.test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { choose, kept, name, words, readGoal, writeGoal, START } from '../site/assets/js/keep.js';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');
const cases = JSON.parse(read('../shared/comparison/v1/cases.json')), example = JSON.parse(read('../shared/comparison/v1/example.json'));
const html = read('../site/index.html'), part = html.slice(html.indexOf('id="keep-speed"'), html.indexOf('id="overclock"'));
let passed = 0; const same = (a, b, what) => { assert.deepEqual(a, b, what); passed++; }, ok = (a, what) => { assert.ok(a, what); passed++; };
const plain = (s) => s.replace(/<[^>]+>/g, '');

/* The rows of the page are the published example, and nothing else. */
const rows = [...part.matchAll(/data-target="(\w+)" data-runs="(\d+)" data-generation="([\d.]+)" data-prompt="([\d.]+)" data-chip="([\d.]+)"/g)].map(([, t, n, g, p, w]) => ({ target: t === 'off' ? null : +t, runs: +n, generation: +g, prompt: +p, chip: +w }));
same(rows, example.rows.map((r) => ({ target: r.gpuTargetPct, runs: r.runs, generation: r.decodeTps, prompt: r.promptTps, chip: r.chipW })), 'the page prints the shared example');

/* The shared cases, in the order given and turned round. */
const goal = (c) => ({ generation: c.minGeneration, prompt: c.minPrompt });
for (const c of cases.example) for (const list of [rows, [...rows].reverse()]) same(choose(list, goal(c)).chosen.target, c.expected, `example at ${c.minGeneration}/${c.minPrompt}`);
for (const c of cases.rows) { const list = c.rows.map(([target, runs, generation, prompt, chip]) => ({ target, runs, generation, prompt, chip })); for (const l of [list, [...list].reverse()]) same(choose(l, goal(c)).chosen.target, c.expected, c.name); }

/* Every goal a visitor can set: exactly one row is chosen, it meets the goal, and no other row that meets it used less. */
for (let g = 50; g <= 100; g++) for (const p of [null, ...Array.from({ length: 71 }, (_, i) => i + 30)]) {
  const c = choose(rows, { generation: g, prompt: p }), w = words(c), fit = c.rows.filter((r) => r.fast && r.reads);
  if (c.rows.filter((r) => r.reason === 'chosen').length !== 1 || !fit.includes(c.chosen) || fit.some((r) => r.chip < c.chosen.chip)) assert.fail(`goal ${g}/${p}`);
  // No figure in a sentence may contradict its own reason after rounding.
  for (const r of c.rows) { const [a, b] = w.parts(r); if ((parseFloat(a) >= g) !== r.fast || (p !== null && (parseFloat(b) >= p) !== r.reads)) assert.fail(`rounding hides a miss at ${g}/${p}: ${a} ${b}`); }
}
passed++;

/* Words: why one target gives way to another. */
const at = (generation, prompt = null) => words(choose(rows, { generation, prompt }));
same([at(95).headline, at(95).cost, at(95).why], ['GPU 30% used the least chip power that met your goal.', '66.2 W instead of 86.0 W. Generation kept 95.8% of its speed, long prompts 71.8%.', 'Why not GPU 10%? It used 32.1 W, but kept only 59.4% of generation speed. You asked for 95%.'], '95%');
same([at(95, 85).headline, at(95, 85).cost, at(95, 85).why], ['GPU 50% used the least chip power that met your goal.', '81.7 W instead of 86.0 W. Generation kept 98.6% of its speed, long prompts 88.3%.', 'Why not GPU 30%? It used 66.2 W, but kept only 71.8% of long-prompt speed. You asked for 85%.'], '95% and 85%');
same([at(95, 90).headline, at(95, 90).cost], ['Keep current defaults for this goal.', 'No measured GPU target kept the speed you asked for.'], 'only limits off is left');
same(at(59).why, 'No measured setting used less chip power.', 'the lowest row');
same([kept(0.94996, 95, false), kept(0.95, 95, true), kept(0.99999, 100, false)], ['94.996%', '95.0%', '99.999%'], 'more digits where one would hide a miss');
const list = [{ target: null, runs: 2, generation: 100, prompt: 100, chip: 40 }, { target: 50, runs: 2, generation: 99, prompt: 99, chip: 41 }];
same(words(choose(list, { generation: 90, prompt: null })).cost, 'The GPU targets that kept the speed used no less chip power.', 'a target that uses more');
for (const bad of [[], rows.slice(1), [rows[0], rows[0]], [{ ...rows[0], chip: NaN }, rows[1]], [{ ...rows[0], generation: 1e30 }, rows[1]]]) { assert.throws(() => choose(bad, START), RangeError); passed++; }

/* What is printed is what the script would write for the goal the page starts with. */
const start = choose(rows, START), w = words(start), text = (id) => plain(part.match(new RegExp(`id="keep-${id}"[^>]*>(.*?)</`))[1]);
same([text('goal'), text('headline'), text('cost'), text('why'), text('side')], [w.goal, w.headline, w.cost, w.why, name(start.chosen.target)], 'printed words');
const trs = [...part.matchAll(/<tr( class="([\w ]+)")? data-target="(\w+)".*?<\/tr>/g)];
same(trs.length, 4, 'four rows');
for (const [tr, , cls = '', t] of trs) {
  const r = start.rows.find((x) => x.target === (t === 'off' ? null : +t)), [g, p] = w.parts(r), cells = [...tr.matchAll(/<(?:td|th)[^>]*>(.*?)<\/(?:td|th)>/g)].map((m) => plain(m[1]).trim()), lit = [...tr.matchAll(/stroke-dasharray="([\d.]+) 100"/g)].map((m) => +m[1]);
  same(cells, [name(r.target), `${r.generation.toFixed(1)} ${g}`, `${r.prompt.toLocaleString('en-US')} ${p}`, `${r.chip.toFixed(1)} W ${kept(r.power)}`, w.reason(r)], `printed row ${t}`);
  same(lit, [r.generationKept, r.promptKept, r.power].map((v) => +(v * 100).toFixed(2)), `printed bars ${t}`);
  same(cls.includes('chosen'), r === start.chosen, `printed mark ${t}`);
}
const lanes = [...part.matchAll(/data-lane="(\w+)".*?translate\(0 ([\d.]+)\).*?<b>(.*?)<\/b>.*?<b>(.*?)<\/b>/g)].map((m) => m.slice(1));
const shares = [...part.matchAll(/<p class="k-fig"><b>[\d.,]+<\/b> <span>(.*?)<\/span>/g)].map((m) => m[1]);
same(shares, [...w.parts(start.chosen), kept(start.chosen.power)], 'printed shares in the split picture');
same(lanes, [['generation', (100 - start.chosen.generationKept * 100).toFixed(2), '132.9', '138.7'], ['prompt', (100 - start.chosen.promptKept * 100).toFixed(2), '1,132', '1,576'], ['chip', (100 - start.chosen.power * 100).toFixed(2), '66.2', '86.0']], 'printed split picture');

/* The six worked goals: the choice, and every percentage in the reason belongs to a measured row. */
const goals = [...part.slice(part.indexOf('id="goals-table"')).matchAll(/<tr><td[^>]*>(.*?)<\/td><td[^>]*>(.*?)<\/td><th[^>]*>(.*?)<\/th><td[^>]*>(.*?)<\/td><\/tr>/g)];
same(goals.map((m) => m.slice(1, 4)), cases.example.map((c) => [`${c.minGeneration}%`, c.minPrompt === null ? 'Off' : `${c.minPrompt}%`, name(c.expected)]), 'worked goals');
const known = new Set(start.rows.flatMap((r) => [kept(r.generationKept), kept(r.promptKept)]));
for (const m of goals) for (const [f] of m[4].matchAll(/\d+\.\d%/g)) ok(known.has(f), `${f} was measured`);

/* With limits off chosen, the split picture has the target of the reason to show, and it always misses something. */
for (const [g, p, t] of [[95, 90, 50], [100, null, 50], [99, 30, 50]]) { const c = choose(rows, { generation: g, prompt: p }), { next } = words(c); same([c.chosen.target, next.target, next.fast && next.reads], [null, t, false], `limits off at ${g}/${p} compares with GPU ${t}%`); }

/* The browser may put old values back into a form after the page has drawn. Then the controls and the answer would differ. */
for (const id of ['generation', 'guard', 'prompt', 'divider']) ok(new RegExp(`<input[^>]*id="keep-${id}"[^>]*autocomplete="off"`).test(part), `keep-${id} starts fresh`);

/* What the linked results say about variation is not hidden. */
ok(/130\.7–135\.6 tok\/s/.test(read('../docs/benchmarks.md')) && plain(part).includes('GPU 30% generated 130.7 to 135.6 tokens per second') && 130.7 / 138.7 < .95, 'the known range of GPU 30%');

/* The address takes only goals the controls can show. */
for (const [search, want] of [['', START], ['?keep=95&prompts=85', { generation: 95, prompt: 85 }], ['?keep=60', { generation: 60, prompt: null }], ['?keep=49', START], ['?keep=1e2', START], ['?keep=95&prompts=<b>', START], ['?prompts=85', START], ['?keep=100&prompts=101', { generation: 100, prompt: null }]]) same(readGoal(search), want, search);
same(writeGoal('?platform=mac&prompts=85', { generation: 96, prompt: null }), '?platform=mac&keep=96', 'other words of the address stay');

/* It must stay true on the day of the next release: nothing of it is offered in 2.5.0. */
ok(/Not in version 2\.5\.0\. Versions after 2\.5\.0 have/.test(plain(part)), 'home page says from which version on');
const guide = read('../site/guide.html'); ok(/id="compare-runs"[\s\S]{0,400}Version 2\.5\.0 doesn’t have this/.test(guide), 'guide says it too');
console.log(`keep the speed you need: ${passed} checks passed`);
