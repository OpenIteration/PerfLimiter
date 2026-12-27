# Pictures of the new look

Original work: every shape is made from the numbers in the scripts, with no file, texture or font from elsewhere. Drawn with Blender 5.3.1 on
the processor (Cycles). Nothing here goes into the app or the website; only the finished pictures do. Each strip holds
nine views from -12 to 12 degrees side by side, and one of them is shown. No 3D file is in the app: the only live 3D, the computer on the
Hardware page, is built in code (`MachineScene.swift`), and so are its finished pictures below.

| Script | Model | Pictures | Where |
| --- | --- | --- | --- |
| `chip_fan.py` | A processor on its own contacts, one corner cut, with a fan in the middle and one amber ring | `Resources/look/fan-strip.webp` (9 × 112 px) | Settings → Limits, beside "Fans" |
| | | `site/assets/img/chip-fan.webp` (416 px) | end of the home page |
| `orbs.py` | A glass orb over a graphite bowl with one, three or seven blocks, one of them amber | `Resources/look/orb-{small,medium,large}.webp` (9 × 112 px) | Settings → AI models, beside "Does my model fit?" |
| `MachineScene.swift` | The computer of the Hardware page, a notebook or a desktop with its number of fans | `Resources/look/machine-*.heic` (2064 × 688 px) | Settings → Hardware, until a part is chosen or the picture is turned |

The orb shows the class of the chosen model size: up to 10 billion parameters, up to 40 billion, or more. It is no reading, and its number of
blocks is no figure. The blades of the fan never turn, because that would look like one. Both pictures are hidden from VoiceOver.

## Make them again

```sh
B="blender --background --factory-startup --python-exit-code 1 --python"      # OUT is a folder outside of the repository
$B art/orbs.py -- OUT --strips                                # copy OUT/orb-*.webp to Resources/look
$B art/chip_fan.py -- --out OUT --size 192 --samples 256 --strip
$B art/chip_fan.py -- --out OUT --size 1024 --samples 224
magick OUT/chip-fan-strip.png -filter Lanczos -resize 1008x112! OUT/s.png
cwebp -metadata none -q 80 -alpha_q 80 -m 6 -sharp_yuv OUT/s.png -o Resources/look/fan-strip.webp
magick OUT/chip-fan.png -trim +repage -gravity center -background none -extent '%[fx:max(w,h)*1.02]x%[fx:max(w,h)*1.02]' -resize 416x416! OUT/c.png
cwebp -metadata none -q 80 -alpha_q 90 -m 6 -sharp_yuv OUT/c.png -o site/assets/img/chip-fan.webp
```

The computer is drawn by the app's own scene and has to be made again after every change of it; a test compares the two:

```sh
PERFLIMITER_WRITE_STILLS=1 swift test --filter everyFinishedPictureIsWhatTheSceneDraws
```

`orbs.py` without `--strips` and `chip_fan.py` also write light `.glb` and `.blend` files. They aren't kept here, because nothing uses them.
The pictures in the repository were made on 24 December 2026. The strip of the fan was scaled down from its WebP copy instead of the PNG.
