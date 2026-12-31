import std/unittest
import leaf/frame_clock

suite "bounded120Hz frame deadlines":
 test "first deadline is one120Hz interval ahead":
  check nextFrameDeadline(0,1_000_000_000)==1_008_333_333
 test "early messages do not move a pending deadline":
  check nextFrameDeadline(1_008_333_333,1_004_000_000)==1_008_333_333
 test "late frame advances on the original grid without catch-up":
  check nextFrameDeadline(1_008_333_333,1_030_000_000)==1_033_333_332
 test "exact due deadline advances once":
  check nextFrameDeadline(1_008_333_333,1_008_333_333)==1_016_666_666
 test "waitable100ns interval rounds up and never arms zero":
  check frameDue100ns(1_008_333_333,1_000_000_000)== -83_334
  check frameDue100ns(1_000,1_000)== -1
  check frameDue100ns(1_000,1_001)== -1
 test "invalid clock values and overflow fail closed":
  expect ValueError:discard nextFrameDeadline(0,-1)
  expect ValueError:discard nextFrameDeadline(-1,1)
  expect ValueError:discard nextFrameDeadline(0,high(int64))
  expect ValueError:discard frameDue100ns(-1,1)
  expect ValueError:discard nextFrameDeadline(0,1,0)
  expect ValueError:discard nextFrameDeadline(0,1,1_000_000_001)

suite "adaptive display refresh pacing":
 test "common desktop rates produce rounded-up waitable intervals":
  for hz in [60,120,144,165,240]:
   let interval=frameIntervalNs(hz)
   check normalizeRefreshRate(hz)==hz
   check interval==1_000_000_000'i64 div hz
   check nextFrameDeadline(0,0,interval)==interval
   check nextFrameDeadline(interval,interval-1,interval)==interval
   check nextFrameDeadline(interval,interval,interval)==interval*2
 test "slow frames skip missed grid slots without catch-up bursts":
  let interval=frameIntervalNs(165)
  let base=1_000_000_000'i64
  let first=nextFrameDeadline(0,base,interval)
  check first==base+interval
  let late=base+interval*4+interval div 3
  let next=nextFrameDeadline(first,late,interval)
  check next==base+interval*5
  check next>late
  check next-first>=interval*4
 test "window monitor mode wins then composition cadence then 60Hz fallback":
  check resolveDisplayRefreshHz(144,60)==144
  check resolveDisplayRefreshHz(0,240)==240
  check resolveDisplayRefreshHz(1,0)==60
  check resolveDisplayRefreshHz(0,0)==60
  check resolveDisplayRefreshHz(5000,120)==120
  check resolveDisplayRefreshHz(60,144)==60
  for invalid in [-1,0,1,23,1001,high(int)]:
   check not validRefreshRate(invalid)
   check normalizeRefreshRate(invalid)==60
