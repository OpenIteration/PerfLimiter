#!/bin/zsh
# Makes the app's pictures for the website and the README from the app's own views: a made-up Mac, made-up apps, nothing on screen.
# Usage: web/film/pictures.sh [folder with the drawings of an earlier run]        (needs ImageMagick with WebP and AVIF)
# After it: web/scene/shots.mjs top, web/film/render.mjs --social and web/film/banner.mjs, which show the panel too.
set -euo pipefail
cd "${0:A:h}/../.."
raw=${1:-}
if [[ -z $raw ]]; then
  raw=$PWD/build/pictures; home=$(mktemp -d); trap 'rm -rf "$home"' EXIT; mkdir -p "$raw"
  CFFIXED_USER_HOME=$home PERFLIMITER_SNAPSHOT_DIR=$home/p PERFLIMITER_SNAPSHOT_ISOLATED=1 PERFLIMITER_APPS=example PERFLIMITER_PICTURES=$raw swift test --filter SitePictures
fi
img=site/assets/img
# name, drawing, cut-out in its pixels (three to a point), width on the page, quality. The list beside a Settings page is left out:
# macOS draws its glass only on a real screen.
cut() { magick "$raw/$2.png" -crop "$3" +repage -resize "$4x" -strip -alpha off -define webp:method=6 -quality "$5" "$img/$1.webp" 2>/dev/null; magick identify -format '%f %wx%h %b\n' "$img/$1.webp" }
cut panel-hero      panel-on-dark        1080x1284+0+0       720  86
cut menu-off        panel-off-dark       1080x1060+0+0       720  84
cut panel           panel-on-dark        1080x3888+0+0       720  80
cut panel-fans      panel-sustained-dark 990x432+45+2745     654  84
cut row-limit-on    panel-on-dark        990x120+45+1921     990  84
cut row-limit-off   panel-off-dark       990x120+45+1693     990  84
cut row-cpu         panel-off-dark       990x168+45+2043     990  84
cut row-fans        panel-off-dark       990x130+45+2450     990  84
cut apps-menu       panel-budgets-dark   1080x645+0+1080     720  84
cut apps-window     apps-list-dark       1341x1920+0+0       808  84
cut apps-inspector  apps-chosen-dark     1239x1745+1341+0    908  84
cut monitor         now-dark             2250x1410+450+15    1632 82
cut ai              ai-dark              2160x1112+510+940   1440 82
cut check           check-dark           2160x380+510+40     1200 84
cut goals           goals-dark           2160x1437+495+1290  1440 82
cut replay          replay-dark          2250x2085+450+0     1440 82
cut inside          inside-dark          2250x2010+450+0     1440 82
cut compare         compare-dark         2040x1310+0+130       1200 82
cut find            find-dark            2250x1440+450+0     1440 82
magick "$raw/panel-on-dark.png" -crop 1080x1284+0+0 +repage -resize 720x -strip -alpha off -quality 66 $img/panel-hero.avif 2>/dev/null
png() { magick "$raw/$2.png" -resize "$3x" -strip -alpha off -dither None -colors 256 -define png:compression-level=9 "docs/images/$1.png" 2>/dev/null; magick identify -format '%f %wx%h %b\n' "docs/images/$1.png" }
png popover    panel-on-dark    720
png app-budget apps-chosen-dark 1720
