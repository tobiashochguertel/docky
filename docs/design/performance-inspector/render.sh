#!/usr/bin/env bash
# Render the Performance Inspector wireframes from the committed HTML/CSS.
#
# Usage: ./render.sh
# Env:   CHROME=/path/to/Google Chrome   (override the default macOS path)
set -euo pipefail
cd "$(dirname "$0")"

CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
OUT="../../assets"

render() {
  local url="$1" target="$2" profile attempt
  rm -f "$target"
  for attempt in 1 2; do
    profile="$(mktemp -d)"
    # Chrome can write the screenshot and still exit non-zero, so judge by the file.
    "$CHROME" --headless=new --disable-gpu --hide-scrollbars --no-first-run \
      --no-default-browser-check --user-data-dir="$profile" \
      --window-size=1600,1000 --force-device-scale-factor=2 \
      --screenshot="$target" "$url" >/dev/null 2>&1 || true
    rm -rf "$profile"
    if [ -s "$target" ]; then
      echo "rendered $target"
      return 0
    fi
    sleep 1
  done
  echo "render failed: $target" >&2
  return 1
}

render "file://$PWD/mockup.html" "$OUT/performance-inspector-mockup.png"
render "file://$PWD/mockup.html?variant=waterfall" "$OUT/performance-inspector-mockup-waterfall.png"
render "file://$PWD/mockup.html?nav=tabs" "$OUT/performance-inspector-tabs.png"
render "file://$PWD/mockup.html?nav=tabs&variant=waterfall" "$OUT/performance-inspector-tabs-waterfall.png"
render "file://$PWD/app-launch.html" "$OUT/performance-inspector-app-launch.png"
render "file://$PWD/app-icons.html" "$OUT/performance-inspector-app-icons.png"
render "file://$PWD/app-icons.html?variant=waterfall" "$OUT/performance-inspector-app-icons-waterfall.png"
render "file://$PWD/states.html?state=slow" "$OUT/performance-inspector-state-slow.png"
render "file://$PWD/states.html?state=hover" "$OUT/performance-inspector-state-hover.png"
render "file://$PWD/states.html?state=glossary" "$OUT/performance-inspector-state-glossary.png"
render "file://$PWD/states.html?state=focus" "$OUT/performance-inspector-state-focus.png"
render "file://$PWD/edge-cases.html?case=empty" "$OUT/performance-inspector-empty.png"
render "file://$PWD/edge-cases.html?case=error" "$OUT/performance-inspector-error.png"
