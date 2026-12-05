#!/bin/sh
# Build this example only. A classic script works on file://, but Nim's
# top-level helpers must not replace another application's globals.
set -eu
cd "$(dirname "$0")/../.."
out=${1:-target/browser-counter}
mkdir -p "$out"
tmp=$(mktemp -d "$out/.build.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
"${NIM:-nim}" js -d:release --path:src --out:"$tmp/main.js" examples/browser_counter/main.nim
{ printf '(function () {\n'; cat "$tmp/main.js"; printf '\n})();\n'; } >"$tmp/counter.js"
cp examples/browser_counter/index.html "$tmp/index.html"
mv "$tmp/counter.js" "$tmp/index.html" "$out/"
