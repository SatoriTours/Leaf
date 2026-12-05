#!/usr/bin/env bash
# Offline integration test. See docs/verification.md for prerequisites.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
leaf=$(realpath "${1:?usage: test_web_layout.sh /path/to/leaf [new-evidence-directory]}")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ $# -gt 1 ]]; then
  mkdir "$2"
  out=$(realpath "$2")
else
  out=$work
fi
export LEAF_LIBRARY="$repo/src"
harness="$repo/tests/js/browser_dom.mjs"
cd "$work"
build() {
  local name=$1 fixture=$2
  timeout 30 "$leaf" init "$name" > "$out/$name-init.log"
  cp "$repo/tests/js/fixtures/${fixture}_app.nim" "$name/src/app.nim"
  (cd "$name"; timeout 90 "$leaf" build --target web) | tee "$out/$name-build.log"
  mkdir "$out/$name-package"
  (cd "$name"; timeout 90 "$leaf" pack --target web --output "$out/$name-package") | tee "$out/$name-pack.log"
  local zip
  zip=$(tail -1 "$out/$name-pack.log")
  (cd "$(dirname "$zip")"; sha256sum -c "$(basename "$zip").sha256")
  unzip -tq "$zip"
  mkdir "$work/$name-extracted"
  unzip -q "$zip" -d "$work/$name-extracted"
}

build Preferred layout_preferred
timeout 75 nim c --hints:off --path:"$repo/src" --nimcache:"$work/ref-cache" -o:"$work/layout-ref" "$repo/tests/js/layout_reference.nim"
for source in built packed; do
  if [[ $source == built ]]; then page=$(tail -1 "$out/Preferred-build.log")
  else page="$work/Preferred-extracted/preferred/index.html"; fi
  timeout 55 node "$harness" --layout-reference "$page" "$out/$source-cases.json" "$out/$source-reference.png"
  timeout 10 "$work/layout-ref" "$out/$source-cases.json"
done

build Controls layout_controls
for source in built packed; do
  if [[ $source == built ]]; then page=$(tail -1 "$out/Controls-build.log")
  else page="$work/Controls-extracted/controls/index.html"; fi
  timeout 55 node "$harness" --layout-controls "$page" unused "$out/$source-controls.png"
done

mkdir "$work/tx"
cp "$repo/tests/js/browser_layout.html" "$work/tx/index.html"
timeout 75 nim js --hints:off --path:"$repo/src" --nimcache:"$work/tx-cache" -o:"$work/tx/test.js" "$repo/tests/js/test_browser_layout.nim"
timeout 55 node "$harness" --layout-transaction "$work/tx/index.html" unused unused

# Keep the exact build/pack inputs used by the public browser receipts when
# saving evidence; the normal no-output run leaves no files behind.
if [[ $# -gt 1 ]]; then
  cp -R "$work/tx" "$out/transaction-page"
  for name in Preferred Controls; do
    cp -R "$(dirname "$(tail -1 "$out/$name-build.log")")" "$out/$name-built"
  done
fi
