### Android layout parity (host JVM, no device)

The Android Views backend supports min/max bounds, explicit weighted shrink and
around/evenly justification for shared linear layout. Fixed-height list rows
keep their logical bounds, but only the slot inside the ancestor-clipped
viewport can draw or receive a hit. Variable-height rows use measured prefix
edges, not the estimate. These are not new wire fields or scroll policies.

Generate frames with the project's Nim toolchain, then replay them using the
existing offline Gradle/Android SDK and cached Robolectric 4.14.1 SDK jars.
From the repository root (set `NIM`, `GRADLE_HOME`, `ANDROID_HOME` and
`ROBOLECTRIC_JARS` for the local installation):

```sh
work=$(mktemp -d)
mkdir "$work/frames"
LEAF_ANDROID_LAYOUT_FRAMES="$work/frames" "$NIM" c -r \
  --nimcache:"$work/nimcache" --out:"$work/parity" tests/nim/test_android_layout_parity.nim
"$GRADLE_HOME/bin/gradle" -p tests/android/lists --offline --no-daemon \
  -PleafEvidence="$work/gradle" -PleafLayoutFrames="$work/frames" \
  -PleafRobolectricJars="$ROBOLECTRIC_JARS" testDebugUnitTest --tests '*LayoutParityTest'
```

This test entry replays the adapter's real bytes through LeafView. It does not
start the app, create a JNI owner, install an APK, or verify a device IME.
The standard project's APK is built separately with `leaf build --target android`.

For the multiline editor fixture, use a separate empty frames directory.
Generate frames from both real adapter suites, then select `*MultilineTest`
instead of `*LayoutParityTest` in the same offline Gradle command:

```sh
for suite in test_android_multiline test_android_list_protected_backend; do
  LEAF_MULTILINE_FRAMES="$work/frames" "$NIM" c -r --nimcache:"$work/$suite-cache" \
    --out:"$work/$suite" "tests/nim/$suite.nim" || exit 1
done
```

The tests use actual LeafView, EditText, InputConnection and RecyclerView;
only outbound JNI facts are recorded in the JVM. The Nim suite exercises the
real owner/callback ABI separately. The wrap/scroll case uses Robolectric's
offline native graphics metrics, not a hardware keyboard or a device IME.

### Android explicit text size (LAV7)

Ordinary text, button and single-/multiline input accept explicit `font_size`
in **DIP, 1..256**, including fractional sizes. This is not SP or a weight
request. An unspecified size uses the freshly themed widget; removing an
override restores that widget's original pixel size (including the theme's
font scaling). Configuration recreation obtains new themed defaults. A host
that separately enables Android TextView auto-size cannot also set a manual
size: Android ignores that setter, so the adapter rejects the conflict before
applying changes rather than turning auto-size off. No other role/widget or
weight support is implied. Earlier hosts retain their old capability and wire
formats; unsupported decoration is rejected in strict mode or individually
filtered in compatible mode.

To reproduce the variable-row test with **Android's actual glyph metrics**,
use the same offline Gradle command, SDK34 jars and frame property above:
1. Set `LEAF_FONT_FRAMES` to an empty frame directory, compile and run
   `tests/nim/test_android_font_size.nim`, then run the Gradle filter
   `--tests '*FontSizeTest.measureVariableRow'`.
2. Copy the two comma-separated values printed as `LEAF_ROW_HEIGHTS` from the
   test XML to environment variable `LEAF_FONT_ROW_HEIGHTS`. Rerun the same Nim
   binary to apply these two detached measurements to **one** variable row at
   the same key, width, scale and source generation.
3. Run `--tests '*FontSizeTest'`. The SDK34 test compares real RecyclerView
   holder heights to fresh native measurements, verifies live vs detached
   measurement for each widget, and replays the failed-apply frame. The
   editor checks use a real Editable/selection; no Android device is needed.

### Android explicit font weight (LAV8)

On API 28 and later, the same ordinary widgets also accept the existing style
`weight`: `normal`, `medium`, `semibold`, `bold` request 400, 500, 600, 700.
Size and weight are independent. Removing weight restores the widget's own
theme Typeface (which can be null); explicit normal is not a reset. The
owner negotiates LAV7 on API 26–27: strict mode rejects weight, compatible
mode drops only the unsupported field and can still apply size. No minimum
SDK change or approximate bold substitution. The size fixture above also
generates the weight frames used by `FontSizeTest`.

### Android Gallery (ABI9 / ABI10)

From the repo root, set `LEAF_GALLERY_FRAMES` to an empty directory and compile
and run `tests/nim/test_android_gallery.nim`. Run the Gradle command above with
that same directory as `leafLayoutFrames` and select `--tests '*GalleryTest'`.
ABI9 (LAV9, API 26–27) extends LAV7, **without weight**; ABI10 (LAVA, API 28+)
also carries the LAV8 weight. Older JNI still negotiates via MAX_VIEWS_ABI.
Only P1 roles and the title/field roles used by those pages are supported.
Avatar accepts bounded local encoded image sources, not arbitrary paths or raw
BGRX sidecars (up to 64 image avatars per mount, 256 px decoded longest edge).
The SDK34 JVM test drives actual Android widgets, captures outbound facts,
and replays owner-produced frames. It does not launch an installed Activity.

### Notes keyboard viewport (host JVM; no device IME)

Set `LEAF_IME_FRAMES` to an empty directory and compile/run
`tests/nim/test_android_ime.nim`; give that directory to the Gradle command
above as `leafLayoutFrames`, selecting `--tests '*ImeViewportTest'`. The Nim
test drives the actual Notes SQLite model through the Android owner, including
resize rollback and rotation followed by system-Back begin/confirm. The JVM
tests use SDK 28/29 with synthetic already-fitted decor sizes and SDK 34 with
explicit system-bar/IME insets. They check the editor, footer, selection,
composition, and rotation focus ticket, not a real keyboard or device.

Generated APKs declare `adjustResize`. API 26–29 uses the decor-fitted window;
API 30+ opts into edge-to-edge and applies the union of bars/cutout/IME once.
Keyboard resize does not pause/detach the Activity mount or reset the editor.

### Android 正式组件目录、P2 与 resize 回滚

LAVB / LAVC（ABI11 / ABI12）分别扩展无权重 / 有权重的 Gallery 帧。
正式启动先展示四类目录，每页最多五项；P1 快速浏览仍可返回。ABI9/10
的应用工厂保留 P1 首屏，目录不承诺 P2。主视图未接通的条目保持禁用。
动画使用同一 Leaf 受管时钟，不另起 View 定时器。不要用 ABI 编号指代 SDK 版本。

在同一空目录分别生成上文 Gallery 和 Notes IME 帧，再选
`*GalleryTest`、`*ImeViewportTest`、`*ResizeActivityTest`。
Gallery trace 是单个正式 owner 接收真实目录按钮事件产生的逐帧记录；
JVM 端重放并实际点击 View，两者不是端到端 JNI。
ResizeActivityTest 经真实 Activity 生命周期和主 Looper，替换出站 JNI：
回滚成功不提交新尺寸、不自动重试，新的布局通知合并为一次；
回放失败停止帧和布局。旧布尔 resize 入口保留原有失败语义。
