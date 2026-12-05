# Run the DOM counter

From the repository root with Nim 2.2.6 (`NIM` may be the full path to the compiler):

```sh
out=target/browser-counter
sh examples/browser_counter/build.sh "$out"
```

The script invokes `nim js -d:release` and scopes the generated classic script so its top-level helpers do not replace page globals. Open `target/browser-counter/index.html` in Chromium. No server, Web CLI, network resources or packages are required. **增加 +1** increments the count; **重置** resets it. Reset is initially disabled. Tab/Enter or a real mouse click uses the native button. JavaScript `element.click()` is untrusted and deliberately does not deliver business input.

## Mounting

`leaf/backends/browser_dom` exports `mountDom(root, application, mode = strict)`. Supply an HTML mount element and a component application (here the original `counterApp()`). Keep the returned mount and call `mount.close()` when done. It owns its Runtime/session, listeners and one child of the supplied root; siblings and the rest of the document are left alone.

This host consumes the managed typed batch for plain row/column, text, button, controlled single/multiline inputs, and ordinary boolean checkbox/switch. Layout uses flex direction, gap, padding, width/height (auto, fixed or fill), align and justify. It maps authored color, font size and weight, text via textContent, and enabled state via native disabled properties. Button names come from their text. Required unsupported controls/layout and unsupported control behaviours are rejected before DOM apply. In compatible mode the existing capability policy reports and filters unsupported optional decorations/variants; the example explicitly uses it because Leaf's stock button requests the **primary** variant, while this host uses the browser's ordinary button. Strict mode rejects that variant.

Normal updates preserve DOM objects. Apply failure can rebuild the last accepted subtree and rebind listeners with a new mount generation. Do not cache elements across recovery. This slice does not provide a lifecycle/animation frame loop, background work, storage, or a general web runner.

## Repeat the interaction check

With Node 22+ and Chromium on PATH, from the same shell:

```sh
cp tests/js/browser_dom.html "$out/test.html"
"${NIM:-nim}" js --path:src --out:"$out/test.js" tests/js/test_browser_dom.nim
node tests/js/browser_dom.mjs "$out/index.html" "$out/test.html" "$out/counter.png"
```

The harness opens a temporary sandboxed profile over a local debugging **pipe**. It checks the public entry first (accessibility tree, actual input, style and screenshot). A second page imports that entry and adds test-only transaction/teardown probes. No screenshot comparison substitutes for visual review.

For the native editor interaction fixture, compile `tests/js/test_browser_edit.nim`
instead of `test_browser_dom.nim` into a separate copy of the test page.
Run `node tests/js/browser_dom.mjs --edit PROJECT_INDEX TEST_HTML SCREENSHOT.png`,
where PROJECT_INDEX is the actual `leaf build --target web` output of the shared
ParityProbe multiline project. Only the fixture exports transaction probes.


For the boolean fields regression, build `tests/js/test_browser_boolean.nim`
to `test.js` beside a copy of `tests/js/browser_dom.html`. Run
`node tests/js/browser_dom.mjs --booleans PROJECT_INDEX FIXTURE_HTML SCREENSHOT.png`
with a fresh `leaf init ParityProbe` whose `src/app.nim` is replaced by
`tests/js/fixtures/boolean_app.nim` (keep the original message asset). Use
`leaf build --target web` for the public page.
The same driver can open the extracted Web pack without an HTTP server.
