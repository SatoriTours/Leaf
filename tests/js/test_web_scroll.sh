#!/usr/bin/env bash
# Offline browser regression for virtual lists and finite ScrollArea.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
leaf=$(realpath "${1:?usage: test_web_scroll.sh /path/to/leaf [new-evidence-directory]}")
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
compiler="${NIM:-nim}"
cd "$work"

timeout 30 "$leaf" init ScrollPage > "$out/scroll-init.log"
cp "$repo/tests/js/fixtures/scroll_app.nim" "ScrollPage/src/app.nim"
(cd ScrollPage; timeout 90 "$leaf" build --target web) | tee "$out/scroll-build.log"
page=$(tail -1 "$out/scroll-build.log")
timeout 60 node "$harness" --scroll "$page" public "$out/public-scroll.png" | tee "$out/public-scroll.log"

timeout 30 "$leaf" init DocsScroll > "$out/docs-init.log"
cp "$repo/tests/js/fixtures/docs_scroll_app.nim" "DocsScroll/src/app.nim"
(cd DocsScroll; timeout 90 "$leaf" build --target web) | tee "$out/docs-build.log"
docsPage=$(tail -1 "$out/docs-build.log")
timeout 60 node "$harness" --scroll "$docsPage" docs "$out/docs-scroll.png" | tee "$out/docs-scroll.log"

mkdir "$work/dom"
cp "$repo/tests/js/browser_scroll.html" "$work/dom/index.html"
timeout 75 "$compiler" js --hints:off --path:"$repo/src" \
  --nimcache:"$work/dom-cache" -o:"$work/dom/test.js" \
  "$repo/tests/js/test_browser_scroll.nim"
timeout 60 node "$harness" --scroll "$work/dom/index.html" dom "$out/dom-scroll.png" | tee "$out/dom-scroll.log"

if [[ $# -gt 1 ]]; then
  cp -R "$work/dom" "$out/dom-page"
  cp -R "$(dirname "$page")" "$out/public-page"
  cp -R "$(dirname "$docsPage")" "$out/docs-page"
fi
