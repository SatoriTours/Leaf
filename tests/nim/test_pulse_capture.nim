{.define: leafPulseTesting.}
import std/[unittest, os, sequtils]
import leaf/gallery_speech_protocol
import leaf/speech/pulse_capture

type Fake = ref object
  order: seq[string]
  starts, stops, destroys, sinkStops, sinkCancels, feeds: int
  pending: seq[byte]
  ready: bool
  pollProblem: PulseProblem

proc fakeSink(f: Fake): PulseSink =
  pulse_capture.testSink(
    proc(data: openArray[byte]): PulseSinkResult =
      inc f.feeds
      PulseSinkResult(problem: PulseProblem.none,
        facts: @[SpeechFact(kind: SpeechFactKind.partial, text: "p")]),
    proc(): PulseSinkResult =
      inc f.sinkStops
      f.order.add("sink-stop")
      PulseSinkResult(problem: PulseProblem.none,
        facts: @[SpeechFact(kind: SpeechFactKind.final, text: "final")]),
    proc() =
      inc f.sinkCancels
      f.order.add("sink-cancel"))

proc fakeSource(f: Fake): PulseSource =
  pulse_capture.testSource(
    proc(): PulseProblem = (inc f.starts; PulseProblem.none),
    proc(data: var seq[byte], ready: var bool): PulseProblem =
      data = f.pending
      f.pending = @[]
      ready = f.ready
      f.pollProblem,
    proc() = (inc f.stops; f.order.add("source-stop")),
    proc() = (inc f.destroys; f.order.add("source-destroy")))

proc setup(): tuple[f: Fake, s: PulseSession] =
  let f = Fake()
  (f, newPulseSession(fakeSource(f), fakeSink(f)))

proc setupClock(clock: PulseClock): tuple[f: Fake, s: PulseSession] =
  let f = Fake()
  (f, newPulseSession(fakeSource(f), fakeSink(f), clock))

proc beginCapture(f: Fake, s: PulseSession) =
  check s.allow() == PulseProblem.none
  check s.setEligible(true) == PulseProblem.none
  check s.start().kind == PulseEventKind.none
  f.ready = true
  let started = s.poll()
  check started.len >= 1 and started[0].kind == PulseEventKind.started

suite "Pulse capture candidate":
  test "allow does not grant eligible and start waits for ready":
    let (f, s) = setup()
    check s.phase() == PulsePhase.denied
    check s.allow() == PulseProblem.none
    check s.start().kind == PulseEventKind.error
    check s.start().problem == PulseProblem.notPermitted
    check f.starts == 0
    check s.setEligible(true) == PulseProblem.none
    check s.start().kind == PulseEventKind.none
    check s.phase() == PulsePhase.starting
    check f.starts == 1
    check s.poll().len == 0
    f.ready = true
    let ready = s.poll()
    check ready.len == 1 and ready[0].kind == PulseEventKind.started
    check s.phase() == PulsePhase.capturing
    check s.cancel() == PulseProblem.none

  test "repeated allow does not change phase":
    let (f, s) = setup()
    check s.allow() == PulseProblem.none
    let before = s.phase()
    check s.allow() == PulseProblem.none
    check s.phase() == before
    check f.starts == 0

  test "ineligible start never calls source":
    let (f, s) = setup()
    check s.allow() == PulseProblem.none
    check s.setEligible(false) == PulseProblem.none
    check s.start().kind == PulseEventKind.error
    check f.starts == 0

  test "stop closes capture before one final":
    let (f, s) = setup()
    beginCapture(f, s)
    f.pending = @[1'u8, 2'u8]
    let partial = s.poll()
    check partial.anyIt(it.kind == PulseEventKind.partial)
    let stopped = s.stop()
    check stopped.len == 1 and stopped[0].kind == PulseEventKind.final
    check stopped[0].fact.text == "final"
    check f.order == @["source-stop", "sink-stop", "source-destroy"]
    check f.sinkStops == 1 and f.sinkCancels == 0
    check s.stop().len == 0
    check s.cancel() == PulseProblem.closed

  test "focus loss terminates and requires a new session":
    let (f, s) = setup()
    beginCapture(f, s)
    var alias = s
    check s.setEligible(false) == PulseProblem.none
    check f.stops == 1 and f.sinkCancels == 1 and f.destroys == 1
    check f.sinkStops == 0
    check s.phase() == PulsePhase.denied
    check alias.cancel() == PulseProblem.closed
    check s.start().kind == PulseEventKind.error
    let f2 = Fake()
    let fresh = newPulseSession(fakeSource(f2), fakeSink(f2))
    check fresh.allow() == PulseProblem.none
    check fresh.setEligible(true) == PulseProblem.none
    check fresh.start().kind == PulseEventKind.none
    check f2.starts == 1

  test "deny stops and delivers no final":
    let (f, s) = setup()
    beginCapture(f, s)
    check s.deny() == PulseProblem.none
    check f.stops == 1 and f.sinkCancels == 1
    check s.start().kind == PulseEventKind.error
    check f.starts == 1
    check s.stop().len == 0

  test "cancel discards partial and delivers no final":
    let (f, s) = setup()
    beginCapture(f, s)
    f.pending = @[1'u8, 2'u8]
    check s.poll().anyIt(it.kind == PulseEventKind.partial)
    check s.cancel() == PulseProblem.none
    check f.sinkStops == 0 and f.sinkCancels == 1
    check s.cancel() == PulseProblem.closed

  test "time limit covers connection and silent stream":
    var now = 0'i64
    let clock = proc(): int64 = now
    let (f, s) = setupClock(clock)
    check s.allow() == PulseProblem.none
    check s.setEligible(true) == PulseProblem.none
    check s.start().kind == PulseEventKind.none
    now = PulseTotalMs
    let r = s.poll()
    check r.len == 1 and r[0].kind == PulseEventKind.error
    check r[0].problem == PulseProblem.timeout
    check f.stops == 1 and f.sinkCancels == 1 and f.destroys == 1
    check s.stop().len == 0

  test "lost stream cleans owner and delivers no final":
    let (f, s) = setup()
    f.pollProblem = PulseProblem.lost
    check s.allow() == PulseProblem.none
    check s.setEligible(true) == PulseProblem.none
    check s.start().kind == PulseEventKind.none
    let r = s.poll()
    check r.len == 1 and r[0].kind == PulseEventKind.error
    check r[0].problem == PulseProblem.lost
    check f.stops == 1 and f.sinkCancels == 1 and f.destroys == 1
    check s.stop().len == 0

  test "last ref without stop destroys source once":
    let f = Fake()
    proc run() =
      let s = newPulseSession(fakeSource(f), fakeSink(f))
      check s.allow() == PulseProblem.none
      check s.setEligible(true) == PulseProblem.none
      check s.start().kind == PulseEventKind.none
    run()
    check f.destroys == 1 and f.sinkCancels == 1
    check f.sinkStops == 0

  test "source and sink claims are single-use":
    let f = Fake()
    let source = fakeSource(f)
    let sink = fakeSink(f)
    let first = newPulseSession(source, sink)
    check first != nil
    check newPulseSession(source, sink) == nil
    check first.cancel() == PulseProblem.none

when defined(leafPulseCapture):
  test "actual C source is submitted asynchronously and rejects missing socket":
    let source = openPulseSource("unix:/tmp/leaf-pulse-no-such-socket", "leaf-capture")
    let f = Fake()
    var s = newPulseSession(source, fakeSink(f))
    check s != nil
    check s.allow() == PulseProblem.none
    check s.setEligible(true) == PulseProblem.none
    let submitted = s.start()
    check submitted.kind in {PulseEventKind.none, PulseEventKind.error}
    if submitted.kind == PulseEventKind.none:
      var events: seq[PulseEvent]
      var i = 0
      while i < 200 and events.len == 0:
        events = s.poll()
        if events.len == 0: sleep(1)
        inc i
      check events.len == 1 and events[0].kind == PulseEventKind.error
      check events[0].problem in {PulseProblem.connectFailed,
        PulseProblem.streamFailed, PulseProblem.lost}
    check s.cancel() == PulseProblem.closed

  test "actual C rejects invalid endpoint and empty source before connect":
    let f = Fake()
    let badServer = openPulseSource("unix:relative", "leaf-capture")
    var a = newPulseSession(badServer, fakeSink(f))
    check a.allow() == PulseProblem.none
    check a.setEligible(true) == PulseProblem.none
    let ra = a.start()
    check ra.kind == PulseEventKind.error and ra.problem == PulseProblem.invalidServer
    check a.cancel() == PulseProblem.closed
    let emptySource = openPulseSource("unix:/tmp/leaf-pulse-no-such-socket", "")
    var b = newPulseSession(emptySource, fakeSink(f))
    check b.allow() == PulseProblem.none
    check b.setEligible(true) == PulseProblem.none
    let rb = b.start()
    check rb.kind == PulseEventKind.error and rb.problem == PulseProblem.invalidSource
    check b.cancel() == PulseProblem.closed
    let multi = openPulseSource("unix:/tmp/a,unix:/tmp/b", "leaf-capture")
    var c = newPulseSession(multi, fakeSink(f))
    check c.allow() == PulseProblem.none
    check c.setEligible(true) == PulseProblem.none
    let rc = c.start()
    check rc.kind == PulseEventKind.error and rc.problem == PulseProblem.invalidServer
    check c.cancel() == PulseProblem.closed
    let nul = openPulseSource("unix:/tmp/a" & '\0' & "b", "leaf-capture")
    var e = newPulseSession(nul, fakeSink(f))
    check e.allow() == PulseProblem.none
    check e.setEligible(true) == PulseProblem.none
    let re = e.start()
    check re.kind == PulseEventKind.error and re.problem == PulseProblem.invalidServer
    check e.cancel() == PulseProblem.closed
    let spaced = openPulseSource("unix:/tmp/a b", "leaf-capture")
    var sp = newPulseSession(spaced, fakeSink(f))
    check sp.allow() == PulseProblem.none
    check sp.setEligible(true) == PulseProblem.none
    let rs = sp.start()
    check rs.kind == PulseEventKind.error and rs.problem == PulseProblem.invalidServer
    check sp.cancel() == PulseProblem.closed
    let defaultSource = openPulseSource("unix:/tmp/leaf-pulse-no-such-socket", "@DEFAULT_SOURCE@")
    var ds = newPulseSession(defaultSource, fakeSink(f))
    check ds.allow() == PulseProblem.none
    check ds.setEligible(true) == PulseProblem.none
    let rd = ds.start()
    check rd.kind == PulseEventKind.error and rd.problem == PulseProblem.invalidSource
    check ds.cancel() == PulseProblem.closed
    let monitor = openPulseSource("unix:/tmp/leaf-pulse-no-such-socket", "alsa_output.monitor")
    var mn = newPulseSession(monitor, fakeSink(f))
    check mn.allow() == PulseProblem.none
    check mn.setEligible(true) == PulseProblem.none
    let rm = mn.start()
    check rm.kind == PulseEventKind.error and rm.problem == PulseProblem.invalidSource
    check mn.cancel() == PulseProblem.closed

  test "cancel removes owner even if sink cancel raises":
    let f = Fake()
    let source = fakeSource(f)
    let sink = pulse_capture.testSink(
      proc(data: openArray[byte]): PulseSinkResult = PulseSinkResult(),
      proc(): PulseSinkResult = PulseSinkResult(),
      proc() = raise newException(ValueError, "cancel failure"))
    let s = newPulseSession(source, sink)
    check s.allow() == PulseProblem.none
    check s.setEligible(true) == PulseProblem.none
    check s.start().kind == PulseEventKind.none
    check s.cancel() == PulseProblem.none
    check f.destroys == 1

  test "stop removes owner even if sink stop raises":
    let (f, _) = setup()
    let source = fakeSource(f)
    let sink = pulse_capture.testSink(
      proc(data: openArray[byte]): PulseSinkResult = PulseSinkResult(),
      proc(): PulseSinkResult = raise newException(ValueError, "stop failure"),
      proc() = inc f.sinkCancels)
    let s = newPulseSession(source, sink)
    check s.allow() == PulseProblem.none
    check s.setEligible(true) == PulseProblem.none
    check s.start().kind == PulseEventKind.none
    f.ready = true
    check s.poll()[0].kind == PulseEventKind.started
    let r = s.stop()
    check r.len == 1 and r[0].kind == PulseEventKind.error
    check f.destroys == 1 and f.sinkCancels == 1
    check s.phase() == PulsePhase.failed
