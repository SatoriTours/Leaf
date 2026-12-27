# GTK4 host checks

From the repository root on Linux x86_64, with Nim 2.2.6+, GCC, pkg-config,
GTK 4.14+ development files, Xvfb, xauth, xdotool, Python 3 and Weston:

```sh
bash scripts/test_desktop_linux.sh --list
bash scripts/test_desktop_linux.sh
```

The runner discovers every `tests/linux/test_*.nim`. Its default is a GTK4
build followed by a private X11 display. `test_gtk_target` and
`test_gtk_workspace_tree` compile and run without a display.
`test_gtk_composition` adds `-d:leafProtocolProbes` to assert the exact counts
of full prepares and layouts for live edits. The edit-events suite runs
again with `--slow-start`. The modal fixture uses actual X11
pointer and keyboard input. `test_gtk_modal_surface` is the only suite the
runner also runs under headless Weston with `GDK_BACKEND=wayland`. It uses
GTK controllers to exercise the Wayland focus and dismissal contract.

`test_gtk_modal_focus` runs under X11 by default. When running this probe
manually under Wayland on Ubuntu or Omarchy with Sway, keep a keyboard
device connected to the Sway seat throughout the run. Disconnecting it
causes the GtkWidget focus assertion to fail.

Use `--without-wayland` on an X11-only host. The log marks Wayland as skipped.
With the default options, missing tools or GTK development files return 2
before the tests start and a compositor that fails to become ready fails the
Wayland case. A compile error, test failure, or timeout fails the run. The
runner records each exit code and keeps the logs in a unique directory under
`LEAF_DESKTOP_TEST_DIR` (defaults to the system temporary directory).
`LEAF_DESKTOP_JOBS` controls parallel compilation batches and defaults to 2.
When adding a no-display or special-mode suite, register its mode in the
runner and check the discovery output.

The suite covers GTK reconciliation, edit/submit/click order, focus, theme
ink, document heights, narrow-window reachability, structured labels,
popovers and modal ownership. Gallery P1/P2 fixtures cover selected native
roles and names, accepted/rejected input, image fallback and mounted
animation release. Accessibility test contexts exercise GTK's properties.
A physical Wayland session, real IME and assistive technology remain separate
checks. Run the [real desktop projects and performance capture][desktop] for
the shared Bookshelf, Notes and Gallery entry paths.

[desktop]: ../../benchmarks/DESKTOP.md
