## Cold hand-off budget in a fresh process.
##
## scripts/test_win32.nim runs each tests/windows/test_*.nim in its own process,
## so this file must stay a single test with no earlier case in the same binary:
## the measurement then starts after no Win32 window was ever created here.
##
## Approved guard: Leaf's first mount/close growth is compared with the growth
## of a pure Win32 first GUI use measured in an independent fresh process of
## this same binary (`--bare-platform-control`). The control module is imported
## first so its dispatch runs before unittest and before any Leaf module
## initialisation; no in-process warm-up is used for the comparison.
import ./cold_platform_control
import std/unittest
import std/exitprocs   # real failing exit code for this binary's unittest
import ./list_cold_case

suite "cold hand-off budget (fresh process)":
  test "cold hand-off growth stays within the platform first-use cost plus two per resource, then repeats stay flat":
    let failures = runColdPlatformRelativeCase()
    for failure in failures: echo "cold_failure: ", failure
    check failures.len == 0
