## Cold hand-off budget in a fresh process.
##
## scripts/test_win32.nim runs each tests/windows/test_*.nim in its own process,
## so this file must stay a single test with no earlier case in the same binary:
## the measurement then starts after no Win32 window was ever created here.
import std/unittest
import ./list_cold_case

suite "cold hand-off budget (fresh process)":
  test "cold hand-off growth is bounded by the row topology, then repeats stay flat":
    runColdHandOffCase()
