## Windows host suite dispatch, kept free of Windows imports so the
## accumulate-and-continue contract stays testable on every platform.
##
## One broken suite must not hide the state of the others: every isolated suite
## still runs, each failure keeps its name and exit code, and the run is still
## red whenever anything failed. Only toolchain-level problems may fail fast,
## and those are raised by the caller's own step, not swallowed here.

type
  SuiteFailure* = object
    name*: string ## suite file name, e.g. test_win32_popover.nim
    code*: int ## exit code of that suite's isolated process

proc runWindowsSuites*(names: openArray[string],
    runOne: proc(name: string): int {.closure.},
    failures: var seq[SuiteFailure]) =
  ## Run every suite in order, continuing after ordinary failures.
  for name in names:
    stdout.writeLine("SUITE " & name)
    stdout.flushFile()
    let code = runOne(name)
    if code != 0:
      failures.add SuiteFailure(name: name, code: code)
      stderr.writeLine("FAILED " & name & " exit=" & $code)
      stderr.flushFile()

proc exitCode*(total: int, failures: openArray[SuiteFailure]): int =
  ## 0 only when every isolated suite passed; otherwise a non-zero summary.
  if failures.len == 0:
    stdout.writeLine("Passed all " & $total & " Windows host test suites")
    return 0
  stderr.writeLine("Failed " & $failures.len & " of " & $total &
    " Windows host test suites:")
  for failure in failures:
    stderr.writeLine("  " & failure.name & " exit=" & $failure.code)
  1
