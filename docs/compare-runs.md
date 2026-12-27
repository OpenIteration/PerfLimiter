# Compare runs

**Settings → AI models → Compare runs…** answers one question: *which GPU limit used the least chip power while the
model stayed as fast as I need?*

The page only reads figures that somebody measured. It starts no model, measures nothing and changes no setting. To use the
result, set the GPU slider yourself.

## Try it with the example

1. Press **Explore one M4 Max example**. These are the published figures of one Mac, the mean of two runs per setting
   ([benchmarks.md](benchmarks.md#local-llm-real-inference)). They say nothing about your Mac or your model.
2. Set the speed you want to keep, in percent of the speed with limits off.
3. Tick **Also protect long prompts** if you send long texts. A model can answer quickly and still take much longer to read.

| Goal in the example | Result |
|---|---|
| 95 % of generation speed | GPU 30 %: 66.2 W instead of 86.0 W. Generation keeps 95.8 %, long prompts only 71.8 % |
| The same, and 85 % for long prompts | GPU 50 %: 81.7 W. Generation keeps 98.6 %, long prompts 88.3 % |
| The same, and 90 % for long prompts | Limits off. No measured limit kept that speed |

`scripts/demo-compare-runs.sh [folder]` draws these three pages and the empty one as pictures, from the app's own code,
without a window, the helper or a model.

## Your own results

**From the benchmark script.** `scripts/llm-benchmark.py` measures a model behind a local OpenAI-compatible server. It
switches limits while it runs and switches them off at the end, together with fans, GPU memory and app budgets you set
yourself. The page calls anything below five runs per setting good for exploring only.

```bash
scripts/llm-benchmark.py --url http://127.0.0.1:<port>/v1 --model <model-id> --levels default,80,50,30 --runs 5
scripts/compare-runs-export.py build/bench/llm.jsonl --label my-model -o results.json
```

Then press **Open my results…**, choose `results.json`, and confirm that all rows come from the same Mac, model and
settings. The app can't check that for you. The second script measures nothing and never replaces a file.

Each start of the benchmark writes a new `llm.jsonl` over the last one. Keep a copy if you want to compare later.

**By hand.** Press **Copy a blank results file**, save it as `.json` and replace the zeros. A blank file is refused. This
one is filled in with made-up figures:

```json
{
  "schema": "perflimiter.comparison.v1",
  "source": "local-summary",
  "scope": "chip-during-generation",
  "targetKind": "mac-gpu-calibrated-percent",
  "cohort": "made-up-example",
  "rows": [
    {"gpuTargetPct": null, "runs": 3, "decodeTps": 50, "promptTps": 800, "chipW": 40,
     "decodeTpsSpread": 2, "promptTpsSpread": 20, "chipWSpread": 2},
    {"gpuTargetPct": 50, "runs": 3, "decodeTps": 48, "promptTps": 640, "chipW": 30,
     "decodeTpsSpread": 1, "promptTpsSpread": 20, "chipWSpread": 2}
  ]
}
```

At 95 % the page chooses GPU 50 %: 48 of 50 tokens per second is 96 %, and 30 W is less than 40 W. With long prompts
protected at 85 % it stays with limits off, because 640 of 800 is only 80 %.

## The file: `perflimiter.comparison.v1`

A JSON file of at most 1 MiB. Every name below must be spelled as shown. An unknown or repeated name is refused.

| Name | What it holds |
|---|---|
| `schema` | `perflimiter.comparison.v1` |
| `source` | `local-summary` for your own figures. `published-example` is accepted only with the built-in figures |
| `scope` | `chip-during-generation`: the power of the whole chip while the answer was being written, without the prompt |
| `targetKind` | `mac-gpu-calibrated-percent` or `windows-gpu-default-power-percent`. The two are not comparable, so a file has one |
| `cohort` | A label of 1 to 64 letters A–Z, digits, dots, hyphens or underscores. It names runs that belong together |
| `rows` | 1 to 102 rows. Exactly one has limits off |

| Name in a row | What it holds |
|---|---|
| `gpuTargetPct` | `null` for limits off, otherwise a whole number from 0 to 100, each at most once |
| `runs` | How many runs the means come from: a whole number from 1 to 1,000,000 |
| `decodeTps` | Mean generation speed in tokens per second |
| `promptTps` | Mean speed of reading a long prompt, in tokens per second |
| `chipW` | Mean chip power in watts while generating |
| `decodeTpsSpread`, `promptTpsSpread`, `chipWSpread` | May be left out. **The largest run minus the smallest**, in the unit of the mean |

Speeds and power have to be above 0, a spread may be 0. For runs of 49, 50 and 51 tokens per second the mean is 50 and the
spread is 2. It isn't a standard deviation and isn't "plus or minus".

## How the choice is made

1. A row counts when it keeps at least the percentage you asked for. The exact figures are compared, never the rounded
   ones, so 94.96 % does not pass as 95 %.
2. Among those, the row with the lowest chip power wins. Limits off always counts too.
3. **A tie:** at the same power, limits off wins. Between two limits, the higher number wins, because it holds the GPU
   back less.

Only measured rows can win. The page never guesses what 40 % would have done between 30 % and 50 %.

Below the table the page says how far to trust it:

- *Run-to-run variation unknown*: a spread is missing, or a setting was run only once.
- *Uncertain*: the difference in chip power is no larger than the larger spread of the two rows. The row still wins, but
  another set of runs may turn out differently.
- *Good for exploring, not enough to rely on*: a setting has fewer than five runs.

## What it can't tell you

- Battery time, the power of the whole Mac, temperature, noise, or how long a whole job takes.
- What another Mac, model, quantization or server would do.
- Whether the figures in a file are true. It checks their form, not how they were measured.

## Privacy

The file is read once, only after you choose it. Nothing is stored and nothing is sent; the page forgets everything
when you close it. **Copy comparison** leaves out your label, the file name and the model. Choose a label without your name
in it anyway: it is in the file you may share.

## Why older benchmark files are refused

Rows written by older versions of `llm-benchmark.py` don't say how they were measured. They may count the pieces of a stream
instead of tokens, and their power also covers the prompt. No conversion can put that right, so measure again.

The exporter also refuses a session when the server didn't report token counts, an answer was cut off, fewer than three
power readings fell into an answer, the power source changed, runs did different amounts of work, the benchmark was
interrupted, or limits off is missing. It says which line or setting, and why.

**The GPU cap** is checked only as far as the file allows. Refused are: no cap although a limit was asked for, a cap with limits
off, a cap that changed during an answer, different caps in the runs of one setting, and a lower cap for a higher setting.
The file doesn't say how many watts a percentage should have been, so a cap that was wrong in the same way in every run isn't noticed.

## Tests

`RunComparisonTests.swift` (format, choice, ties, wording), `CompareRunsViewTests.swift` (the page) and
`scripts/test-compare-runs.py` (benchmark rows and exporter, with a pretend server and a pretend `plctl`). The shared
cases are in [shared/](../shared/README.md). No test runs a real model.
