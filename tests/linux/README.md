# GTK4 host checks

Run on Linux x86_64 with Nim, GCC, pkg-config, GTK4 development files and Xvfb. From the repository root:

```bash
set -eu
work=$(mktemp -d)
for name in test_bookshelf_gtk test_gtk_edit_events test_gtk_theme test_gtk_reading test_gtk_narrow test_gtk_button_variants test_gtk_gallery_p1 test_gtk_gallery_p2 test_gtk_popup test_gtk_modal_surface; do
  nim c -d:leafGtk4 --nimcache:"$work/$name-cache" --out:"$work/$name" "tests/linux/$name.nim"
  GTK_THEME=Adwaita G_DEBUG=fatal-criticals timeout 20 xvfb-run -a "$work/$name"
done
# Controlled startup-delay case for the GTK signal drain/close boundary:
G_DEBUG=fatal-criticals timeout 12 xvfb-run -a "$work/test_gtk_edit_events" --slow-start
nim c -r --nimcache:"$work/target-cache" --out:"$work/target" tests/linux/test_gtk_target.nim
```

These tests open native GTK windows. They cover model reconciliation, changed/submit/click order, editor focus, per-window theme ink, width-dependent document rows, and scroll reachability below the application's preferred width. They do not exercise a real IME or Wayland compositor. For application-level validation, also launch the actual project CLI and reopen the saved database in a fresh application process.

`test_gtk_gallery_p1` checks native image roles, the field label/entry link, and both rejected and accepted requests on a mapped GtkCheckButton and GtkSwitch. To exercise the actual gallery, use a verified private copy of its project and `leaf build --target linux`. In its X11 window visit the six 基础 P1 shortcuts before moving to 表单 (input/form) and 布局 (root/theme); later non-P1 pages are not covered by this check.

`test_gtk_gallery_p2` uses GTK's test accessibility context to verify retained and updated native alert/radio/group names, complete allocation of the last checkbox, real decoding/fallback of valid and corrupted local PNGs, and sampling/release of a mounted animation. The accessibility checks do not simulate a screen reader.

`test_gtk_modal_surface` asserts the modal contract on both backends. On X11 the dialog must stay the positioned child window;
on Wayland it must be a GTK overlay inside the owner window (one toplevel) that keeps the keyboard, consumes clicks outside an alert
without dismissing it, requests dismissal from Escape, keeps Tab inside, and stays inside the window after a compositor resize.

Run it under `xvfb-run -a` for the X11 path, and with `GDK_BACKEND=wayland` (no `DISPLAY`) inside a real Wayland session for the other;
a headless `weston --backend=headless-backend.so` or `WLR_BACKENDS=headless WLR_RENDERER=pixman sway` session is enough.
Neither run replaces a physical compositor check.

`test_gtk_popup` checks accepted/rejected open, close and select events with actual mapped GTK popovers, including name updates. The P3 gallery keyboard and anchored placement also require driving the real project window.
