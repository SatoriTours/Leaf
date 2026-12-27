#!/bin/sh
set -eu
fail() { printf 'leaf desktop: %s\n' "$*" >&2; exit 1; }
[ "$#" -eq 0 ] || fail 'run without arguments from the extracted application'
case "$0" in */*) parent=${0%/*};; *) parent=.;; esac
bundle=$(CDPATH='' cd -- "${parent:-/}" && pwd -P && printf '.')
bundle=${bundle%??}
[ "$(printf '%s' "$bundle" | LC_ALL=C tr -d '\001-\037\177')" = "$bundle" ] ||
    fail 'the bundle path contains a control character'
binary=$bundle/bin/APP_SLUG
[ -x "$binary" ] || fail 'application binary is missing or not executable'
applications=${XDG_DATA_HOME:-$HOME/.local/share}/applications
case "$applications" in /*) ;; *) fail 'XDG_DATA_HOME must be an absolute path';; esac
mkdir -p -- "$applications"
entry=$applications/APP_ID.desktop
temporary=$(mktemp "$applications/.leaf-desktop.XXXXXXXX")
trap 'rm -f -- "$temporary"' EXIT
trap 'exit 1' HUP INT TERM

# GIO validates /bin/sh before expanding field codes. Pass the path as $1 so
# shell parsing never treats any part of the path as source code.
# Exec quoting happens after desktop string unescaping, and % expands field codes.
printf '[Desktop Entry]\nType=Application\nName=%s\nTerminal=false\n' APP_NAME >"$temporary"
printf '%s' 'Exec=/bin/sh -c "exec \\"\\$1\\"" leaf ' >>"$temporary"
printf '%s\n' "$binary" | LC_ALL=C awk '{
  printf "\042"
  for (i = 1; i <= length($0); ++i) {
    c = substr($0, i, 1)
    if (c == "\\") printf "\\\\\\\\"
    else if (c == "\042" || c == "`" || c == "$") printf "\\\\%s", c
    else if (c == "%") printf "%%%%"
    else printf "%s", c
  }
  print "\042"
}' >>"$temporary"
icon=APP_ICON
if [ -n "$icon" ]; then
    [ -f "$bundle/resources/$icon" ] || fail 'application icon is missing'
    printf 'Icon=%s/resources/%s\n' "$bundle" "$icon" | sed 's/\\/\\\\/g' >>"$temporary"
fi
mv -fT -- "$temporary" "$entry"
printf '%s\n' "$entry"
