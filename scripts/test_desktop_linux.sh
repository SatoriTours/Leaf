#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")/.."
usage() { echo "Usage: bash scripts/test_desktop_linux.sh [--without-wayland] [--list]" >&2; }
wayland=true
list=false
for arg in "$@"; do
  case "$arg" in
    --without-wayland) wayland=false ;;
    --list) list=true ;;
    *) usage; exit 2 ;;
  esac
done

shopt -s nullglob
sources=(tests/linux/test_*.nim)
(("${#sources[@]}")) || { echo "No Linux desktop tests found" >&2; exit 2; }
modes() {
  case "$1" in
    test_gtk_target|test_gtk_workspace_tree) echo headless ;;
    test_gtk_edit_events) echo x11 slow-start ;;
    test_gtk_modal) echo x11-interaction ;;
    test_gtk_modal_surface) echo x11 wayland ;;
    *) echo x11 ;;
  esac
}
if "$list"; then
  for source in "${sources[@]}"; do
    name=$(basename "$source" .nim)
    printf '%s %s\n' "$name" "$(modes "$name")"
  done
  exit
fi

missing() { echo "BLOCKED: $*" >&2; exit 2; }
for command in "${NIM:-nim}" gcc pkg-config timeout Xvfb xvfb-run xauth xdotool python3; do
  command -v "$command" >/dev/null || missing "requires $command"
done
pkg-config --atleast-version=4.14 gtk4 || missing "requires GTK4 development files >= 4.14"
if "$wayland"; then
  command -v weston >/dev/null || missing "requires Weston for the Wayland modal test (use --without-wayland for an X11-only run)"
fi
parallel=${LEAF_DESKTOP_JOBS:-2}
[[ $parallel =~ ^[1-9][0-9]*$ ]] || missing "LEAF_DESKTOP_JOBS must be a positive integer"
logs=$(mktemp -d "${LEAF_DESKTOP_TEST_DIR:-${TMPDIR:-/tmp}}/leaf-linux-tests.XXXXXXXX") || exit 2
work=$(mktemp -d) || exit 2
trap 'rm -rf -- "$work"' EXIT
echo "Linux desktop logs: $logs"

run_wayland() (
  unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET
  export XDG_RUNTIME_DIR="$work/wayland-runtime" GDK_BACKEND=wayland
  mkdir -m 700 "$XDG_RUNTIME_DIR" || exit 2
  export WAYLAND_DISPLAY=leaf-test
  timeout 60s weston --backend=headless-backend.so --socket="$WAYLAND_DISPLAY" \
    --idle-time=0 --width=1600 --height=1000 --log="$logs/weston.log" &
  compositor=$!
  trap 'kill "$compositor" 2>/dev/null || :; wait "$compositor" 2>/dev/null || :' EXIT
  for ((attempt=0; attempt<100; attempt++)); do
    [[ -S $XDG_RUNTIME_DIR/$WAYLAND_DISPLAY ]] && break
    kill -0 "$compositor" 2>/dev/null || break
    sleep 0.05
  done
  [[ -S $XDG_RUNTIME_DIR/$WAYLAND_DISPLAY ]] || { echo "BLOCKED: Weston did not create a socket"; exit 2; }
  timeout 25s "$1"
)

run_test() (
  source=$1
  name=$(basename "$source" .nim)
  scenarios=$(modes "$name")
  flags=()
  [[ $scenarios == headless ]] || flags=(-d:leafGtk4)
  if [[ $name == test_gtk_composition ]]; then
    flags+=(-d:leafProtocolProbes)
  fi
  printf 'COMPILE %s %s\n' "$source" "${flags[*]}"
  timeout 240s "${NIM:-nim}" c --hints:off --parallelBuild:2 "${flags[@]}" --nimcache:"$work/$name-cache" --out:"$work/$name" "$source"
  code=$?
  printf 'COMPILE %s exit=%s\n' "$name" "$code"
  ((code == 0)) || exit 1
  failed=0
  for mode in $scenarios; do
    printf 'RUN %s %s\n' "$name" "$mode"
    case "$mode" in
      headless) timeout 20s env -u DISPLAY -u WAYLAND_DISPLAY -u WAYLAND_SOCKET "$work/$name" ;;
      x11) timeout 30s xvfb-run -a env GDK_BACKEND=x11 "$work/$name" ;;
      slow-start) timeout 20s xvfb-run -a env GDK_BACKEND=x11 "$work/$name" --slow-start ;;
      x11-interaction)
        timeout 40s xvfb-run -a env GDK_BACKEND=x11 python3 -B scripts/test_desktop.py --modal "$work/$name" --output "$logs/modal-interaction" ;;
      wayland)
        if ! "$wayland"; then echo "SKIPPED: Wayland disabled explicitly"; continue; fi
        run_wayland "$work/$name" ;;
    esac
    code=$?
    printf 'RUN %s %s exit=%s\n' "$name" "$mode" "$code"
    ((code == 0)) || failed=1
  done
  exit "$failed"
)

export GTK_THEME=Adwaita G_DEBUG=fatal-criticals GSK_RENDERER=cairo GTK_A11Y=none
# Separate caches/displays keep concurrent tests from sharing generated files or focus.
pids=()
names=()
failed=0
collect() {
  local index
  for index in "${!pids[@]}"; do
    if ! wait "${pids[index]}"; then failed=1; fi
    cat "$logs/${names[index]}.log"
  done
  pids=()
  names=()
}
for source in "${sources[@]}"; do
  name=$(basename "$source" .nim)
  run_test "$source" >"$logs/$name.log" 2>&1 &
  pids+=("$!")
  names+=("$name")
  if (("${#pids[@]}" >= parallel)); then collect; fi
done
collect
echo "Linux desktop exit=$failed (logs: $logs)"
exit "$failed"
