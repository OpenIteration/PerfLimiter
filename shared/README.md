# Shared files

Small JSON files that the Mac and the Windows app agree on. They hold test data and one built-in example. There is no
shared program and no service: each app reads the files with its own code and its own tests.

| Folder | Schema | What it is | Used by |
|---|---|---|---|
| `comparison/v1/example.json` | `perflimiter.comparison.v1` | The one M4 Max example of [Compare runs](../docs/compare-runs.md) | The Mac app, which has the same figures built in |
| `comparison/v1/template.json` | same | The blank file for your own results. Refused until the zeros are replaced | The Mac app (**Copy a blank results file**) |
| `comparison/v1/cases.json` | none | Which row must win for a goal, ties and spreads included | `RunComparisonTests.swift` |
| `reading/v1/examples.json` | `perflimiter.reading.v1` | One value that was read, or the reason why it wasn't | `SharedRecordsTests.swift` |
| `capability/v1/examples.json` | `perflimiter.capability.v1` | What is known about one control on one computer | same |
| `goal/v1/examples.json` | `perflimiter.goal.v1` | What a person wants, what is allowed, and what is not | same |
| `plan/v1/examples.json` | `perflimiter.plan.v1` | What would be changed, for how long, and what would stop it | same |
| `session/v1/examples.json` | `perflimiter.session.v1` | What was done with a plan and what is still to be given back | same |

The last five are a proposal for a common format. **No released app writes or reads these records.** Their Swift types
are in the test, not in the app, until something needs them. The figures and computers in them are made up; they are
neither measurements nor a list of supported hardware.

## How a file with records is built

```json
{"schema": "perflimiter.reading.v1", "note": "…",
 "records": [{"about": "…", "record": {}}],
 "refused": [{"why": "…", "record": {}}]}
```

A reader has to accept every record under `records` and refuse every one under `refused`, for the reason given. Some
entries also say what has to follow from the record: `provenHere`, `conflicts`, `checks` or `restorePending`.
Fields are required unless the text below says that they can be missing.

Rules for all five:

- `id` names a goal, plan or session. A plan's `goal` and a session's `plan` are such names.
- What isn't known is left out. `null` is never written, and 0 is a value, not "unknown".
- Times are UTC in ISO 8601. Elapsed time comes from `monotonicSeconds`, never from the clock on the wall.
- `evidence` is one of `unit` (a test of the code), `simulated` (a pretend device), `vm` (a virtual machine), `physical`
  (that computer) or `untested`. One never stands in for another.

## The five records

**Reading.** `quantity`, `scope`, `status` (`measured`, `estimated`, `missing`), `value`, `unit`, `source`, `time`,
`monotonicSeconds`, `ageSeconds`, `segment`, and where they apply `partOf` and `missingReason`.
A missing reading has a reason and no value. `partOf` names the larger reading that already contains this one: GPU power
is part of chip power, so the two are never added. Sleep, a gap or another sensor starts a new `segment`; no line and no
sum crosses from one segment to the next.

**Capability.** `control`, `device`, `os`, `driver` if there is one, and five separate questions, each with an `answer`
(`yes`, `no`, `unknown`) and its `evidence`: `found` (is it there?), `readable`, `mayChange` (may this version change it?),
`effectMeasured`, `restoreVerified`. A yes that nobody tested is refused. A control counts as proven on a computer only
when finding, reading, effect and restoring were all seen on that computer itself; a write to a pretend device doesn't count.

**Goal.** `id`, `task`, `requirements` (each with `quantity`, `unit`, and `atLeast`, `atMost` or both), `preferences` with the most important one first,
`allowed`, `excluded` and `consented` controls, `expires`. Consent for something that isn't allowed is refused, and so is a requirement without a bound. Wishes
that cannot both hold are listed as conflicts for the person to settle.

**Plan.** `id`, `goal`, `madeAt`, `expires`, `madeFor`, `changes`, `uncertainty`, `durationSeconds`, `stopWhen`, `alternatives`,
and `predicted` only when there is something to predict from.
`madeFor` has `device`, `owner`, `powerSource` and `basedOn`, the name of the set of results the plan was made from (`none` if
there is none). Each of the `changes` has `control`, `from`, `to`, `unit` and `reversible`. `predicted` has `quantity`, `low`, `high` and `unit`.
A plan with an empty `stopWhen` is refused, and so is one whose `low` is above its `high`. A plan never changes. It is over
when its time is up or any part of `madeFor` is different.

**Session.** `id`, `plan`, `approved` controls, `steps` and `controls`. Each step has a `step` and a `result` (`done`, `failed`).
Each control has `control`, `requested`, `readBack` if it could be read, `effect` (`measured`, `notSeen`, `unknown`) and
`restoration` (`verified`, `pending`, `notNeeded`). An accepted setting and a useful effect are two different things.

What a reader refuses in a session:

- A control that isn't in `approved`.
- Steps in another order than `preview`, `validate`, `apply`, `readBack`, `observe`, `release`, `verify`, `report`. One may be
  left out only after another failed. A session that is still under way simply ends early.
- `apply` after `preview` or `validate` failed.
- Once `apply` is there, done or failed: an approved control that isn't listed, or `notNeeded`. A write that failed may have
  changed something, so what wasn't seen to be back is `pending`, and it stays in the report.
- `verified` without a `verify` step that is done.

## Changing a format

A file under `v1` keeps its meaning. A new field that old readers could misread, or a changed one, gets a new folder `v2`
with a new schema name, and the reader for `v1` stays. A reader refuses a schema it doesn't know.

Check the files: `swift test --filter SharedRecords` and `swift test --filter RunFileReading`.
