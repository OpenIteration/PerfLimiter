# PerfLimiter website

`site/` is published at <https://openiteration.github.io/PerfLimiter/>. Plain HTML, CSS and small JavaScript modules. Only the 3D scene has a build step, and its results are kept in `site/`. This folder holds the tools around it and is never published.

| Path | What it is |
| --- | --- |
| `site/index.html`, `assets/home.css`, `assets/js/` | Home page. `demo.js` is the measured example, `support.js` the tip box, `lib.js` shared helpers |
| `site/assets/tour.css`, `assets/js/{mode,tour,timeline}.js` | The tour. `mode.js` chooses 3D or the simple view before the first paint, `timeline.js` holds cameras, steps and the movement of every part as plain numbers, `tour.js` connects them to the page: chapters, the comparison, history and focus |
| `site/assets/keep.css`, `assets/js/keep.js` | “Keep the speed you need”: which measured setting used the least chip power and kept the speed asked for. The rows are printed in `index.html` and read from there. Same rule and cases as the app (`shared/comparison/v1/`) |
| `site/assets/apps.css`, `assets/js/apps.js` | The “Manage one app” example. Fixed sample numbers, no reading of the visitor’s Mac. Its units, limits and words follow `AppResources.swift` in the app |
| `web/scene/` | Source of the 3D instrument: `build.py` (Blender), `pack.mjs`, `src/world.js` (three.js), `shots.mjs` (still pictures), `cards.mjs` with `cards.py` (the pictures on the five chapter plates) |
| `site/guide.html`, `assets/guide.css`, `assets/js/guide.js` | User guide |
| `site/data/release.json` | The release the pages are allowed to describe, written by `release.py --record`. The pages carry its version and file links, for a visitor without JavaScript or without an answer from GitHub |
| `site/data/benchmarks.json` | The measured results. The tables in both pages must match it; `check.py` compares them |
| `Resources/donate/wallets.json`, `qr/` | The only source of addresses. The site never contains one itself |
| `web/film/` | Source of the 24-second film, its poster and the social image, and of the Overclock film (`overclock/`) |
| `site/assets/overclock-mac-*` | The Overclock film, wide (16:9) and tall (9:16), each with poster and captions. `site/assets/js/reel.js` picks the version and loads it on the visitor's click |
| `site/assets/overclock.mp4` | The first Overclock film, 20 seconds with music. Its source isn't in this repository |
| `site/assets/img/` | Pictures of the app, all drawn off screen by `web/film/pictures.sh` with a made-up Mac and made-up apps, so the pages call them example data. `panel-hero` is the main picture and the sheet of glass in the 3D scene (`SHEET` in `timeline.js`, which has its size). `monitor` is the page Now, which was called Monitor up to 2.5.0 |

## Preview and check

```sh
web/stage.sh                 # same steps as the Pages workflow, into build/site/PerfLimiter
python3 web/check.py         # links, old anchors, results, QR fingerprints, no typed address, claims against the release record
node web/serve.mjs           # http://127.0.0.1:8942/PerfLimiter/
```

Before the site or a new version goes online:

```sh
python3 web/release.py           # is the offered DMG the tested one? Tag, commit, Build run, names, checksums, and the record
python3 web/release.py --record  # after a release: rewrite site/data/release.json and the links in both pages (downloads the files), then commit them
python3 web/release.test.py      # what that check must refuse, without a network
```

`site/data/release.json` says which release the pages may make claims about. The Pages workflow runs `check.py` (versions,
file links, macOS requirement, signing) and `release.py --gate` (tag, commit, Build run, file checksums) before it deploys.
If either fails, nothing is published and the last site stays online. A new release therefore needs a new record before the
next site change can go out; the download buttons still follow the newest release by themselves.

A successful Build run counts if it built exactly the tagged files: the tagged commit, or a commit with the same git tree,
such as the release branch before it was merged. `--no-download` takes GitHub's own checksum of each file and says so in the record.

Browser tests need the tools once: `cd web && npm install && npx playwright install webkit`, plus Google Chrome.

```sh
node web/timeline.test.mjs   # cameras, steps and reversals, without a browser
node web/keep.test.mjs       # the choice in “Keep the speed you need”: shared cases, words and printed figures, without a browser
node web/test.mjs            # Chrome and WebKit; ONLY=support or ONLY=apps runs one group, ONLY=keep the choice by speed, ONLY=tour the 3D tour
```

`ONLY=targets`, `first` and `wording` check the 44 px targets, the first screen with its view switch, and the cancel and offline wording. The `tour` group needs a computer with hardware graphics. Without it, the group says it was skipped.

The tests answer every GitHub and CoinGecko request with a fixture and never send money.
For Lighthouse, start the preview and run `web/node_modules/.bin/lighthouse http://127.0.0.1:8942/PerfLimiter/`. GitHub allows 60 anonymous API requests an hour per address. After that it answers 403, the page keeps its plain download links, and Lighthouse reports a console error.

## Movement

`site/assets/js/feel.js` is the one place that moves buttons and cards; its styles are in `home.css`, and `web/feel.json` holds the springs and
limits it shares with the app (`Sources/PerfLimiter/Feel.swift`). Rules: the action runs first and nothing waits for it; words and click areas stand
still; only transform, translate, rotate, scale and opacity move; one loop, which ends when everything rests. `lib.js` asks for it (through `look.js`) after the
page has loaded, and never with Reduce Motion, the simple view or data saving: those pages show the same plates and stand still.

- `press` answers every `.btn` by itself. The icon of `.btn-primary` and `.btn-warm` leans up to 3 px to the pointer.
- `space(card)`: a card that is only read may lean up to 2°. A large one leans less: it grows by at most 1.5 px at each edge (`growPx`) and its turn moves a corner by at most about 2.5 px (`turnPx`), so no edge goes further than about 4 px. Not for forms, warnings, donation addresses or QR pictures. A plate is put into the
  card while it has the pointer, or while a control inside it has visible keyboard focus (light in the middle, once the page has stopped scrolling), and taken out again.
  It paints the card's ground and shadow, which the card itself gives up meanwhile. Over a button inside the card the plate stays and only the button's icon leans. If one more child would change the card's height it stays flat.
- `run(node, spring, property, (v) => value)` plays one property along a spring, for anything else.
- With more contrast or forced colours there is no light, rim or shadow: every plate has a plain border instead. The slider and the bars of the example use system colours.
- `level()` is 0 still, 1 light (typing, scrolling, selected text, more contrast, slow pictures) or 2 full. `still()` ends everything.
  `force(n)` and `pictures()` are for tests.
- `space(host, 'room')`: the `.layer` parts of the host shift up to 3, 6 and 9 px against the pointer. The last picture of the home page uses it.
- `site/assets/js/look.js` says what the pages do with the kit: which cards lean, the plate that glides between choices, the signs that pop, and the
  drop above the slider of the measured example. The drop shows the chosen, measured setting while a hand holds the slider; it is hidden from
  VoiceOver, because the figure beside it says the same. Without `look.js` the pages look the same and stand still.
- `assets/img/chip-fan.webp` is original work, drawn by `art/chip_fan.py` and reduced to 416 px; `art/README.md` says how.

`node web/feel.test.mjs` checks the figures, the contrast, the weight and the page in Chrome and WebKit; `SHOTS=folder` keeps pictures.
The 4 kB of the design guide are for the kit alone, `feel.js` with the styles of its plate. `look.js`, what the pages do with it, has its own 1.6 kB, and both
together may weigh 5.6 kB. They load after the page, and not at all in the simple view, so the first view doesn't carry them.

## The instrument

One model made by a script, so every part can be rebuilt and reviewed as text. Units are centimetres, Z is up.

```sh
blender --background --factory-startup --python-exit-code 1 --python web/scene/build.py -- --out build/scene   # Blender 5.3.1
node web/scene/pack.mjs          # quantizes and gzips the model, bundles three.js; --code for the code alone
web/stage.sh
node web/scene/look.mjs build/look 1440x900 0 .137 .26 .428 .553 .757 .876 1   # contact sheet of the camera path
node web/scene/shots.mjs         # still pictures for the first paint, the simple view and failures; `shots.mjs top` draws only that one
node web/scene/cards.mjs         # path-traced close-ups for the chapter plates, from the same model and cameras
```

- A new camera or step belongs in `timeline.js`. Run `web/timeline.test.mjs`, then `shots.mjs`, so that pictures and scene stay the same. `shots.mjs` stops if a picture's name doesn't match the setting at its place in the tour.
- `look.mjs` also takes words: `c2` is the chapter collection with plate 2 in front, `c2o.5` half open, `c2g.5` that plate half way to the lens, `s3g.5` a long jump, `x.62` the comparison with its line at .62.
- `build.py` prints `FIT` lines. They must say that every moving part is clear, in every position the tour uses.
- Silver always means limits off, amber the chosen setting. Labels change only at measured settings. `check.py` compares the printed figures with `benchmarks.json`.
- One canvas serves the tour, the chapter collection and the comparison. Before a plate comes to the lens, the chapter behind it is drawn once into a texture, and the plate shows exactly that picture. A test compares the last frame of the plate with the first frame of the chapter.
- The page draws only while something moves. The marks rest about three seconds after a change. The fans keep turning wherever a blade can be seen (`bladesSeen` in `timeline.js`): 30 pictures a second at the slow speed, up to 60 at the faster ones, and only the blades are moved. They stop when no blade is in view, further down the page, in a hidden tab, behind an open window, while a film plays, in the simple view and with the pause button.
- `spin` in `timeline.js` holds the fan speeds. Every setting has a resting speed; scrolling adds to it within about 0.2 seconds and it runs down over about a second. They never turn back. The speeds are a slowed picture, not real RPM. Before raising `FAN.max`, check the flashing limit of WCAG 2.3.1 again: at 7.6 rad/s, up to 21% of a 341 × 256 window changed brightness together, and the limit is 25%.
- The visitor's scroll works from the first moment. Until the model is here, words and chapter bar follow and `picture` in `tour.js` shows the still of the chapter in view. The scene takes over only after a picture was really drawn for the present place (`show`).
- `mode.js` also keeps the size limits of the tour. Each one has a test ("words fit"). A phone's sliding browser bars never change the view.
- The measured example keeps its space while its figures load, so a shared link lands once. `demo.js` holds the only request for `benchmarks.json`.
- Visitors get the simple view when they choose it, ask for reduced motion or less data, have a small or low window, or lack hardware 3D. It has the same words and controls with the matching pictures. A model that can't load or a lost graphics context leads there too, at the same chapter.
- **The wave.** On the first screen rings of light run over the table: the instrument turns into lines, a white model, flat colour and itself again (`intro` in `timeline.js`, once per visit), and later a see-through sweep passes now and then (`sweep`). `WAVE` in `world.js` holds the shader part that every material shares; without `wave` in a view each material draws exactly what it drew before. The lines come from the model itself and are made in small steps (`lines`). Scrolling, a chosen part, the pause button, a hidden tab, a film and an open window end it, and reduced motion or the simple view never start it. The words don't move or wait. After a change measure flashes (WCAG 2.3.1): on 29 December 2026 at most 2% of a 341 × 256 window flashed more than three times in a second, and the limit is 25%.
- There is no analytics and no live hardware reading. The tour changes only the page.

## Film

```sh
node web/film/render.mjs             # perflimiter-demo.mp4 and demo-poster.jpg, about 20 minutes
node web/film/render.mjs --reuse     # the same, keeping Blender frames that exist (delete build/film35/frames after changing scene.py)
node web/film/render.mjs --animatic  # quick half-size version in build/film35
node web/film/render.mjs --stills    # 15 checking frames in build/film35/stills
node web/film/render.mjs --social    # social.png; draws the website's 3D model
node web/film/banner.mjs             # docs/images/banner.png, the README banner (panel from docs/images/popover.png)
```

### The Overclock film

`web/film/overclock/` holds the source of the Overclock film (21.6 s, 16:9 and 9:16) and of the film about the Gaming profile on the site of PerfLimiter for Windows, which has its own repository. Only the scripts are shared; no code of either app is in them.

- `textures.py` takes a real screenshot of the panel (version 2.4.2, one M4 Max) and sets its own words again more sharply. It stops if a word doesn't match the screenshot. The screenshot isn't in this repository. `enlarge.py` enlarges the Windows app's own test picture.
- `scene.py` is the Blender scene, rendered in pieces by `render.sh`. `gpu.sh` lets only one render run at a time.
- `sound.py` computes the sound. `edit.py` adds the words and writes MP4, poster, captions and transcript; their text is in `text/`.
- `check.py film.mp4` measures flashes (WCAG 2.3.1). Run it after every change of the film.

Copy the results to `site/assets/overclock-mac-*`. After a change, also update the transcript and the note about the film in `index.html` and `guide.html`. The page says before the film that it has fast moving red light, and every link to it ends at the play button.

### The 24-second film

The film lives in `web/film/the-35w-test/` and uses nothing from the tour. `scene.py` is its own Blender scene, `edit.html` draws the frame for any time `t`, `sound.py` computes the sound and `make.mjs` joins them. It needs Blender 5.3.1, FFmpeg with libx264, Python 3 and Chrome. A graphics chip only makes it faster. Strip lengths and figures come from `benchmarks.json`. After a change, also update `perflimiter-demo.vtt` and the transcript in `index.html`.

It is an illustrated walkthrough, not a recording. The menu pictures are drawn by the app; the pointer, zooms and the measuring table are added. The figures are shown as separate averages, never as a live reading.

### New app pictures

```sh
web/film/pictures.sh                 # draws the app's views and cuts them: site/assets/img, docs/images/popover.png and app-budget.png
web/stage.sh && node web/scene/shots.mjs top
node web/film/render.mjs --social
node web/film/banner.mjs
```

The views come from `Tests/PerfLimiterViewTests/SitePictures.swift`. It opens no window on the screen and can't send anything to the helper, so no
limit is applied. `pictures.sh` holds the cut-outs in pixels: after a change of the app, look at every picture. A new height also belongs in the
`width` and `height` of the pages, and that of `panel-hero` in `SHEET`.

The two films still show the menu of the version they were made with, and the pages say so. Their pictures came from the app's older snapshot mode:
`snapshot-states.patch` and `the-35w-test/crop.sh`, which are kept with the film's source and fit only that version.

## Card or PayPal tips

Off by default. To show the button, put one address in `<meta name="perflimiter:support-url" content="">` in `index.html`. Only these forms are accepted (list in `support.js`); anything else stays hidden:

- `https://github.com/sponsors/NAME`
- `https://ko-fi.com/NAME`
- `https://buymeacoffee.com/NAME`
- `https://www.paypal.com/donate?hosted_button_id=ID`
- `https://paypal.me/NAME`

Create the account first and open the address yourself to confirm that it's yours. The page tells visitors that this service handles the payment.

To pause a wallet, set `"disabled": true` in `wallets.json`. A changed QR picture needs a new `sha256` and a real scan before `qr_payload_verified` may be `true`.

## Publish and undo

Merging to `main` runs `.github/workflows/pages.yml`, which stages the site, checks the QR fingerprints, the pages and the release record, and deploys. Download buttons follow the newest stable GitHub release by themselves. Only these names are accepted: `PerfLimiter-<version>.dmg`, `.zip` and their `.sha256` files. The release check also lets `PerfLimiter-<version>-symbols.zip` pass, which the site doesn't offer.

To undo, revert the merge commit and push it to `main`. The previous site returns with the next Pages run; app releases aren't affected.

If the reverted change held the record of the newest release, the revert brings back an older record. The gate then stops the deployment and the faulty
site stays online. So run `python3 web/release.py --record` after such a revert, and commit the record and both pages with it.

After publishing, open the home page, one download, `#donate`, `guide.html` and a missing address.

## Is it working?

The site has no analytics or cookies. Once a week, note three things:

1. **Traffic**: repository → Insights → Traffic, or `gh api repos/OpenIteration/PerfLimiter/traffic/views` and `.../traffic/popular/referrers`. GitHub keeps 14 days and counts the repository, not this website.
2. **Downloads**: write down each file's total and subtract last week's:
   `gh api repos/OpenIteration/PerfLimiter/releases --jq '.[] | .tag_name as $t | .assets[] | [$t, .name, .download_count] | @tsv'`
3. **Tips**: the week's total per coin from your own wallet, or the hosted service's total. Don't record who sent it.

These numbers can't show how many people use the app, whether a visitor became a downloader, or which page led to a tip. Download counts include repeats, bots and your own tests. With small numbers, one post can explain a whole week, so compare several weeks before changing the page.
