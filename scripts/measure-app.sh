#!/bin/bash
# Measures what the app itself costs, for one or more versions side by side. Read-only.
#
#   scripts/measure-app.sh prepare <folder> [<tag>]        a private copy of <tag>, or of this working tree
#        (<folder> must be new or empty, or an earlier copy: everything in that is replaced)
#   scripts/measure-app.sh run <runs> <raw folder> <folder> [<folder> ...]     the versions take turns
#   scripts/measure-app.sh report <raw folder> [<version> ...]     medians, spreads and run counts
#
# Nothing of PerfLimiter on this Mac is started, stopped, asked or changed: `prepare` builds a copy that
# cannot reach the helper (scripts/measure/prepare.py), and `run` starts that copy with a new home
# folder and settings of its own. It draws outside every screen and has no menu-bar item.
# One run takes about seven minutes; PLM_SECONDS (60) shortens the idle stretches to try the script out.
# PLM_PICTURES=<folder> also saves what was drawn.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DOMAIN=PLMeasure                                  # the copy's own settings, named after the program file
usage() { sed -n 4,7p "$0" | sed 's/^# *//' >&2; exit 2; }

# Empties a folder for a new copy, but only one that is empty already or that an earlier `prepare` marked.
# The build products stay, so a second preparation is quick; the sources are always new.
MARK=.pl-measure-copy
empty_own_folder() {
  local dir=$1 entries
  entries=$(ls -A "$dir") || { echo "$dir cannot be read" >&2; return 2; }
  if [ -n "$entries" ] && { [ ! -f "$dir/$MARK" ] || [ -L "$dir/$MARK" ]; }; then
    echo "$dir holds files that this script did not put there: choose a new or empty folder" >&2; return 2
  fi
  : > "$dir/$MARK" || return 2
  find "$dir" -mindepth 1 -maxdepth 1 ! -name .build ! -name measure ! -name "$MARK" -exec rm -rf {} +
}

prepare() {
  local dir=$1 tag=${2:-}
  # Before anything is emptied: a mistyped tag must not cost the earlier copy.
  [ -z "$tag" ] || git -C "$ROOT" rev-parse --verify --quiet "$tag^{tree}" >/dev/null || { echo "no such tag: $tag" >&2; exit 2; }
  mkdir -p "$dir"; dir=$(cd "$dir" && pwd -P)
  case "$dir" in /Applications*) echo "choose a private folder" >&2; exit 2;; esac
  case "$(cd "$ROOT" && pwd -P)/" in "${dir%/}"/*) echo "choose a folder that does not hold this project" >&2; exit 2;; esac
  empty_own_folder "$dir" || exit 2
  if [ -n "$tag" ]; then git -C "$ROOT" archive "$tag" | tar -x -C "$dir"
  else (cd "$ROOT" && git ls-files -z --cached --others --exclude-standard | while IFS= read -r -d '' f; do [ -f "$f" ] && printf '%s\0' "$f"; done |
        tar --null -T - -cf -) | tar -x -C "$dir"; fi
  build() { nice -n 10 swift build -c release -j 4 --package-path "$dir" "$@" 2>&1 | tail -2; }
  # The size of what is shipped, before anything is changed.
  for p in PerfLimiter com.perflimiter.helper plctl plbench; do build --product "$p"; done
  (cd "$dir" && nice -n 10 scripts/build-app.sh >/dev/null 2>&1)
  mkdir -p "$dir/measure"
  : > "$dir/measure/sizes.tsv"
  size() { printf '%s\t%s\n' "$1" "$2" >> "$dir/measure/sizes.tsv"; }
  local app=$dir/build/PerfLimiter.app
  size size.programKB "$(($(stat -f %z "$app/Contents/MacOS/PerfLimiter") / 1024))"
  size size.helperKB "$(($(stat -f %z "$app/Contents/Library/LaunchServices/com.perflimiter.helper") / 1024))"
  size size.bundleKB "$(find "$app" -type f -exec stat -f %z {} + | awk '{s += $1} END {print int(s / 1024)}')"
  rm -f "$dir/measure/app.zip"; ditto -c -k --keepParent "$app" "$dir/measure/app.zip"
  size size.zipKB "$(($(stat -f %z "$dir/measure/app.zip") / 1024))"; rm "$dir/measure/app.zip"
  # The same sources with the measuring code, cut off from the helper.
  python3 "$ROOT/scripts/measure/prepare.py" patch "$dir"
  local flags=(); [ -f "$dir/Sources/PerfLimiter/ReplayDesk.swift" ] && flags=(-Xswiftc -DPL_REPLAY)
  build --product PerfLimiter ${flags[@]+"${flags[@]}"}
  cp "$dir/.build/release/PerfLimiter" "$dir/measure/$DOMAIN"
  # Pictures the views load lie beside a program without a bundle.
  rm -rf "$dir/measure/look" "$dir/measure/donate"
  cp -R "$dir/Resources/donate" "$dir/measure/"; [ -d "$dir/Resources/look" ] && cp -R "$dir/Resources/look" "$dir/measure/"
  # The pages of this version, from its own sources.
  { grep -ohE '\.tag\("(general|limits|ai|optimize|battery|history|hardware|monitor|check|helper|about|support)"\)' "$dir/Sources/PerfLimiter/SettingsView.swift" | sed -E 's/.*"(.*)".*/\1/' || true
    sed -n '/enum SettingsPage/,/^}/p' "$dir/Sources/PerfLimiter/SettingsSidebar.swift" 2>/dev/null | grep -m1 '^ *case general,' | sed 's/case//;s/,/ /g' | tr ' ' '\n' || true
  } | awk 'NF && !seen[$1]++ {print $1}' | paste -sd, - > "$dir/measure/pages"
  echo "ready: $dir ($(cat "$dir/measure/pages"))"
}

# The copy's own settings go, so every run is a first run. macOS keeps an empty list for a while.
holds_settings() { defaults read "$DOMAIN" 2>/dev/null | grep -q '='; }
forget() {
  defaults delete "$DOMAIN" >/dev/null 2>&1 || true
  sleep 1                                          # what the program wrote last can arrive after its end
  ! holds_settings || defaults delete "$DOMAIN" >/dev/null 2>&1 || true
  if holds_settings; then echo "the settings of the copy ($DOMAIN) could not be removed" >&2; return 1; fi
}

once() {      # once <prepared folder> <raw file>
  local dir=$1 raw=$2 home
  home=$(mktemp -d "${TMPDIR:-/tmp}/pl-measure.XXXXXX")
  home=$(cd "$home" && pwd -P)
  python3 "$ROOT/scripts/measure/prepare.py" seed "$home" "$dir"
  { echo "# $(basename "$dir") $(date -u +%FT%TZ), $(sysctl -n hw.model), macOS $(sw_vers -productVersion), $(pmset -g batt | head -1 | sed "s/Now drawing from //;s/'//g")"
    echo "# load before: $(sysctl -n vm.loadavg); busiest: $(ps -axo pcpu=,comm= -r | head -4 | awk '{p=$1; $1=""; n=split($0,a,"/"); printf "%s %s%%, ", a[n], p}')"
    cat "$dir/measure/sizes.tsv"
    local code=0
    CFFIXED_USER_HOME="$home" PERFLIMITER_MEASURE=1 PERFLIMITER_SNAPSHOT_ISOLATED=1 PLM_PAGES=$(cat "$dir/measure/pages") \
      "$dir/measure/$DOMAIN" 2> "$raw.log" || code=$?
    echo "# load after: $(sysctl -n vm.loadavg); exit $code"
  } > "$raw"
  rm -rf "$home"
  forget
  grep -q '; exit 0$' "$raw" || { echo "run failed, see $raw.log" >&2; mv "$raw" "$raw.failed"; return 1; }
}

run() {
  local runs=$1 raw=$2; shift 2
  [[ $runs =~ ^[1-9][0-9]*$ ]] || usage
  if holds_settings || pgrep -x "$DOMAIN" >/dev/null; then echo "settings named $DOMAIN exist already; another measurement may be running" >&2; exit 1; fi
  mkdir -p "$raw"
  local dirs=() d i n=$#
  for d in "$@"; do [ -x "$d/measure/$DOMAIN" ] || { echo "$d is not prepared" >&2; exit 1; }; dirs+=("$(cd "$d" && pwd)"); done
  for i in $(seq 1 "$runs"); do
    # Every other round goes backwards, so no version is always the first.
    for k in $(seq 0 $((n - 1))); do
      [ $((i % 2)) = 1 ] && d=${dirs[$k]} || d=${dirs[$((n - 1 - k))]}
      echo "round $i of $runs: $(basename "$d")"
      once "$d" "$raw/$(basename "$d" | sed 's/^\.//')-$(printf %02d "$i").tsv" || exit 1
    done
  done
  rm -f "$HOME/Library/Preferences/$DOMAIN.plist"
}

case "${1:-}" in
  prepare) [ $# -ge 2 ] || usage; prepare "$2" "${3:-}";;
  run) [ $# -ge 4 ] || usage; shift; run "$@";;
  report) [ $# -ge 2 ] || usage; shift; python3 "$ROOT/scripts/measure/report.py" "$@";;
  *) usage;;
esac
