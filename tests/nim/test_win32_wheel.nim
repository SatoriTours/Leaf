import std/unittest
import leaf/backends/win32/wheel

suite "Win32 vertical wheel motion":
  test "line count, zero and unsigned page setting":
    check wheelStep(0, 24, 170) == 0
    check wheelStep(1, 24, 170) == 24
    check wheelStep(5, 24, 170) == 120
    check wheelStep(0xffffffff'u32, 24, 170) == 170
    check wheelStep(0xffffffff'u32, 1, 0) == 1
    check wheelStep(0xffffffff'u32, 1, -0.5) == 1

  test "small wheel packets sum without rounding to physical pixels":
    var run = startWheelRun(300)
    for i in 1..120:
      run.addWheelDelta(wheelStep(1, 24, 170) / 120, 300)
    check abs(run.wheelTarget(60) - 84.0) < 1e-9

  test "a burst clamps each step even when a reversal follows a boundary":
    for reach in [0.0, 35.0, 450.0]:
      for start in [0.0, reach / 2, reach]:
        var run = startWheelRun(reach)
        var expected = start
        for i in 0..<1024:
          let delta = [-10.0, 15, 500, -20, 30, -15, -1000, 10][i mod 8]
          expected = clamp(expected + delta, 0.0, reach)
          run.addWheelDelta(delta, reach)
          check run.wheelTarget(start) == expected
