## Cross-platform regression for the Windows host suite dispatcher.
import std/unittest
import ../../scripts/win32_test_runner

proc drive(codes: openArray[int]): tuple[visited: seq[string],
    failures: seq[SuiteFailure], status: int] =
  let list = @codes # a closure cannot capture an openArray parameter
  var names: seq[string]
  for i in 0..<list.len: names.add "test_" & $i & ".nim"
  var visited: seq[string]
  var failures: seq[SuiteFailure]
  var index = 0
  runWindowsSuites(names, proc(name: string): int =
    visited.add name
    let code = list[index]
    inc index
    code, failures)
  (visited, failures, exitCode(names.len, failures))

suite "Windows host suite dispatch":
  test "a failing suite still lets the others run and the run stays red":
    let run = drive([2, 0, 7])
    check run.visited == @["test_0.nim", "test_1.nim", "test_2.nim"]
    check run.failures.len == 2
    check run.failures[0].name == "test_0.nim" and run.failures[0].code == 2
    check run.failures[1].name == "test_2.nim" and run.failures[1].code == 7
    check run.status != 0

  test "the first failure is followed by a passing suite, not skipped":
    let run = drive([1, 0])
    check run.visited.len == 2 and run.visited[1] == "test_1.nim"
    check run.failures.len == 1 and run.failures[0].code == 1
    check run.status != 0

  test "every suite passing is green and keeps discovery order":
    let run = drive([0, 0, 0])
    check run.visited == @["test_0.nim", "test_1.nim", "test_2.nim"]
    check run.failures.len == 0
    check run.status == 0

  test "one failure in the middle is reported with its own code":
    let run = drive([0, 3, 0])
    check run.visited.len == 3
    check run.failures.len == 1 and run.failures[0].name == "test_1.nim" and
      run.failures[0].code == 3
    check run.status != 0
