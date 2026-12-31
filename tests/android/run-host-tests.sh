#!/usr/bin/env bash
# The host replay does not build/install an APK or call adb.
set -euo pipefail
if (( $# != 2 )); then
  echo "usage: bash tests/android/run-host-tests.sh {all|actions|lists} NEW_OUTPUT_DIR" >&2
  exit 2
fi
group=$1
case "$group" in all|actions|lists) ;; *) echo "unknown test group: $group" >&2; exit 2;; esac
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
: "${NIM:=nim}" "${GRADLE:=gradle}"
: "${LEAF_ROBOLECTRIC_JARS:?set to a local directory of cached Robolectric JARs}"
jars=$(cd -- "$LEAF_ROBOLECTRIC_JARS" && pwd)
NIM=$(command -v "$NIM")
GRADLE=$(command -v "$GRADLE")
export ANDROID_HOME=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
if [[ ! -f "$ANDROID_HOME/platforms/android-36/android.jar" ||
      ! -x "$ANDROID_HOME/build-tools/36.0.0/aapt2" ]]; then
  echo "existing Android SDK platform 36 and build-tools 36.0.0 required (ANDROID_HOME)" >&2
  exit 2
fi
if [[ -e "$2" || -L "$2" ]]; then
  echo "evidence output must be a new directory: $2" >&2
  exit 2
fi
mkdir -p -- "$2"
out=$(cd -- "$2" && pwd)
mkdir -p "$out"/{bin,frames,logs,nimcache}
"${CC:-cc}" -std=c11 -Wall -Wextra -Werror \
  -I "$root/tests/android/jni_stub" -I "$root/native/android/src/main/c" \
  "$root/tests/android/test_view_version.c" -o "$out/bin/test_view_version" \
  > "$out/logs/view_version.build.log" 2>&1
timeout 15s "$out/bin/test_view_version" > "$out/logs/view_version.log" 2>&1
export GRADLE_USER_HOME="${GRADLE_USER_HOME:-$out/gradle-home}"
cd "$root"

emit() {
  local name=$1 var=$2 dir=$3 source=$4
  local dest="$out/frames/$dir" old
  mkdir -p "$dest"
  old=$(find "$dest" -type f -name '*.lav' -printf . | wc -c)
  timeout 90s "$NIM" c --skipUserCfg:on --hints:off --path:src \
    --nimcache:"$out/nimcache/$name" --out:"$out/bin/$name" "$source" > "$out/logs/$name.build.log" 2>&1
  export "$var=$dest"
  timeout 45s "$out/bin/$name" > "$out/logs/$name.owner.log" 2>&1
  if (( $(find "$dest" -type f -name '*.lav' -printf . | wc -c) <= old )); then
    echo "no new LAV frames from $source ($var)" >&2
    exit 1
  fi
  printf '%s\t%s\t%s\n' "$source" "$var" "$dir" >> "$out/fixture-map.tsv"
}

if [[ "$group" != lists ]]; then
  while read -r name var; do
    emit "$name" "$var" "$name" "tests/nim/test_android_$name.nim"
  done <<'OWNERS'
actions LEAF_ACTION_FRAMES
calendar_owner LEAF_CALENDAR_FRAMES
command_owner LEAF_COMMAND_FRAMES
dialog_owner LEAF_DIALOG_FRAMES
disclosure_owner LEAF_DISCLOSURE_FRAMES
named_inputs_owner LEAF_STRUCTURED_FRAMES
p5_layout_owner LEAF_P5_LAYOUT_FRAMES
p5_navigation_owner LEAF_P5_NAV_FRAMES
p6_data_owner LEAF_P6_DATA_FRAMES
p6_tree_virtual_owner LEAF_P6_TREE_FRAMES
p7_display_owner LEAF_P7_DISPLAY_FRAMES
p7_message_owner LEAF_P7_MESSAGE_FRAMES
p8_editor_owner LEAF_P8_EDITOR_FRAMES
p8_reader_owner LEAF_P8_READER_FRAMES
p8_visual_owner LEAF_P8_VISUAL_FRAMES
p8_workspace_owner LEAF_P8_WORKSPACE_FRAMES
popover_owner LEAF_POPOVER_FRAMES
range_color_owner LEAF_RANGE_COLOR_FRAMES
select_owner LEAF_SELECT_FRAMES
sheet_owner LEAF_SHEET_FRAMES
OWNERS
  # The two focus tests replay the same accepted tree/virtual-list owner turns.
  export LEAF_P6_FOCUS_FRAMES="$LEAF_P6_TREE_FRAMES"
  printf '%s\t%s\t%s\n' tests/nim/test_android_p6_tree_virtual_owner.nim LEAF_P6_FOCUS_FRAMES p6_tree_virtual_owner >> "$out/fixture-map.tsv"
fi
if [[ "$group" != actions ]]; then
  emit gallery LEAF_GALLERY_FRAMES lists tests/nim/test_android_gallery.nim
  emit ime LEAF_IME_FRAMES lists tests/nim/test_android_ime.nim
  emit multiline LEAF_MULTILINE_FRAMES lists tests/android/lists/multiline_frames.nim
  emit layout_parity LEAF_ANDROID_LAYOUT_FRAMES lists tests/nim/test_android_layout_parity.nim
  emit font LEAF_FONT_FRAMES lists tests/nim/test_android_font_size.nim
  emit visual_increment LEAF_VISUAL_FRAMES lists tests/nim/test_android_visual_increment.nim
fi
suites=(actions lists)
if [[ "$group" != all ]]; then suites=("$group"); fi
for suite in "${suites[@]}"; do
  : > "$out/jvm-classes-$suite.txt"
  for f in "tests/android/$suite/src/test/java/dev/leaf/testlists/"*Test.kt; do
    test -f "$f"
    class=${f##*/}; class="dev.leaf.testlists.${class%.kt}"
    printf '%s\n' "$class" >> "$out/jvm-classes.txt"
    printf '%s\n' "$class" >> "$out/jvm-classes-$suite.txt"
  done
done
(cd "$out/frames"; find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum) > "$out/frames.sha256"
# The layout replay directory only exists for the lists suites; actions must not
# declare a missing input directory.
shared_gradle_args=()
if [[ -d "$out/frames/lists" ]]; then
  shared_gradle_args+=("-PleafLayoutFrames=$out/frames/lists")
fi

run_gradle() {
  local rc=0
  timeout 265s "$GRADLE" -p "$root/tests/android/actions" --offline --no-daemon --console=plain --max-workers=2 \
    --project-cache-dir "$out/project-cache" -Pkotlin.compiler.execution.strategy=in-process \
    "-PleafEvidence=$out" "-PleafOwnerFrames=$out/frames" "-PleafRobolectricJars=$jars" \
    -Pandroid.builder.sdkDownload=false testDebugUnitTest "$@" "${shared_gradle_args[@]}" \
    >> "$out/logs/gradle.log" 2>&1 || rc=$?
  return "$rc"
}

# Variable rows take their two heights from Android's own glyph metrics: run the
# detached measurement, feed the printed values back into the same Nim producer,
# then replay the regenerated frames. No synthetic height is accepted.
if [[ "$group" != actions ]]; then
  if ! run_gradle --tests dev.leaf.testlists.FontSizeTest.measureVariableRow; then
    echo "variable-row measurement round trip failed; see $out/logs/gradle.log" >&2
    exit 1
  fi
  results="$out/gradle-build/test-results/testDebugUnitTest"
  heights=$(grep -rho 'LEAF_ROW_HEIGHTS=[0-9.]*,[0-9.]*' "$results" 2>/dev/null | head -1 | cut -d= -f2)
  if [[ ! "$heights" =~ ^[0-9]+(\.[0-9]+)?,[0-9]+(\.[0-9]+)?$ ]]; then
    echo "no LEAF_ROW_HEIGHTS measurement in $results" >&2
    exit 1
  fi
  printf 'LEAF_FONT_ROW_HEIGHTS\t%s\n' "$heights" >> "$out/fixture-map.tsv"
  LEAF_FONT_FRAMES="$out/frames/lists" LEAF_FONT_ROW_HEIGHTS="$heights" \
    timeout 45s "$out/bin/font" > "$out/logs/font.rowheights.log" 2>&1
  for step in 0 1; do
    if [[ ! -f "$out/frames/lists/list-native-$step.lav" ]]; then
      echo "missing list-native-$step.lav after the height round trip" >&2
      exit 1
    fi
  done
  (cd "$out/frames"; find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum) > "$out/frames.sha256"
fi

# Each suite gets its own test JVM: the two Robolectric shadow sets implement the
# same bridge, and one shared JVM would let the wrong sink win the cast.
rc=0
for suite in "${suites[@]}"; do
  suite_args=()
  while IFS= read -r class; do
    suite_args+=(--tests "$class")
  done < "$out/jvm-classes-$suite.txt"
  if run_gradle "${suite_args[@]}"; then
    rm -rf "${out}/test-results-${suite}"
    cp -a "${out}/gradle-build/test-results/testDebugUnitTest" "${out}/test-results-${suite}"
  else
    rc=$?
    cp -a "${out}/gradle-build/test-results/testDebugUnitTest" "${out}/test-results-${suite}" 2>/dev/null || true
    break
  fi
done
printf '%s\n' "$rc" > "$out/jvm.exit"
printf 'Gradle exit %s; outputs: %s\n' "$rc" "$out"
exit "$rc"
