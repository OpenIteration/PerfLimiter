# Icon layers

`1-background.svg` to `4-needle.svg` are the app icon, back to front, on a 1024 canvas with no frame.
`scripts/make-icon.swift` puts them in the rounded square for the `.icns`; `--renders <folder>` writes
every size at 1x and 2x for looking over. `menubar-template.svg` is a one-colour gauge for a menu-bar
template image; the app's menu bar still uses SF Symbols, which also carry its states.

Not made: an Icon Composer `.icon` file and its dark, clear and tinted appearances. Icon Composer comes
with Xcode, which is not installed where this was built; the layers above are its input.
