## Private Linux PulseAudio/PipeWire compatibility capture candidate.
## Explicit single absolute unix: endpoint, explicit source name, async
## libpulse pump, no default server, no autospawn, no pa_simple_read.
import std/monotimes
import ../gallery_speech_protocol
import ./vosk_decoder

const
  PulseSampleRate* = 16000
  PulseChannels* = 1
  PulseFragBytes* = 3200
  PulseTotalMs* = 30_000

type
  PulseProblem* {.pure.} = enum
    none, notPermitted, alreadyStarted, notStarted, invalidServer, invalidSource,
    connectFailed, streamFailed, streamEnded, timeout, lost, closed, sinkFailed
  PulseEventKind* {.pure.} = enum none, started, partial, final, error
  PulseEvent* = object
    kind*: PulseEventKind
    fact*: SpeechFact
    problem*: PulseProblem
  PulseSinkResult* = object
    problem*: PulseProblem
    facts*: seq[SpeechFact]
  PulseStartCb* = proc(): PulseProblem {.closure.}
  PulsePollCb* = proc(data: var seq[byte], ready: var bool): PulseProblem {.closure.}
  PulseStopCb* = proc() {.closure.}
  PulseDestroyCb* = proc() {.closure.}
  PulseFeedCb* = proc(data: openArray[byte]): PulseSinkResult {.closure.}
  PulseSinkStopCb* = proc(): PulseSinkResult {.closure.}
  PulseSinkCancelCb* = proc() {.closure.}
  PulseClock* = proc(): int64 {.closure.}
  PulseSource* = ref object
    startCb: PulseStartCb
    pollCb: PulsePollCb
    stopCb: PulseStopCb
    destroyCb: PulseDestroyCb
    claimed, released: bool
  PulseSink* = ref object
    feedCb: PulseFeedCb
    stopCb: PulseSinkStopCb
    cancelCb: PulseSinkCancelCb
    claimed, released: bool
  PulsePhase* {.pure.} = enum closed, denied, allowed, starting, capturing,
    stopped, cancelled, failed
  PulseOwner = object
    source: PulseSource
    sink: PulseSink
    clock: PulseClock
    phase: PulsePhase
    permitted, eligible, started, released: bool
    startedAt: int64
  PulseSession* = ref PulseOwner

proc defaultClock(): int64 =
  getMonoTime().ticks div 1_000_000

proc clearSource(source: PulseSource) =
  if source == nil: return
  source.startCb = nil
  source.pollCb = nil
  source.stopCb = nil
  source.destroyCb = nil

proc releaseSource(source: PulseSource, started: bool) =
  if source == nil or source.released: return
  source.released = true
  let stopCb = source.stopCb
  let destroyCb = source.destroyCb
  clearSource(source)
  if started and stopCb != nil:
    try: stopCb()
    except Exception: discard
  if destroyCb != nil:
    try: destroyCb()
    except Exception: discard

proc clearSink(sink: PulseSink) =
  if sink == nil: return
  sink.feedCb = nil
  sink.stopCb = nil
  sink.cancelCb = nil

proc releaseSink(sink: PulseSink) =
  if sink == nil or sink.released: return
  sink.released = true
  let cancelCb = sink.cancelCb
  clearSink(sink)
  if cancelCb != nil:
    try: cancelCb()
    except Exception: discard

proc closeCapture(owner: var PulseOwner) =
  if owner.started and owner.source != nil:
    let stopCb = owner.source.stopCb
    if stopCb != nil:
      try: stopCb()
      except Exception: discard
  owner.started = false

proc releaseOwner(owner: var PulseOwner) =
  if owner.released: return
  owner.released = true
  if owner.source != nil:
    releaseSource(owner.source, owner.started)
  if owner.sink != nil:
    releaseSink(owner.sink)
  owner.source = nil
  owner.sink = nil
  owner.clock = nil
  owner.started = false
  owner.phase = PulsePhase.closed

proc `=destroy`(owner: var PulseOwner) =
  try: releaseOwner(owner)
  except Exception: discard

proc newPulseSession*(source: PulseSource, sink: PulseSink,
                      clock: PulseClock = defaultClock): PulseSession =
  if source == nil or sink == nil or source.claimed or source.released or
      sink.claimed or sink.released:
    return nil
  source.claimed = true
  sink.claimed = true
  new(result)
  result.source = source
  result.sink = sink
  result.clock = clock
  result.phase = PulsePhase.denied
  result.permitted = false
  result.eligible = false

proc phase*(session: PulseSession): PulsePhase =
  if session == nil: PulsePhase.closed else: session.phase

proc allow*(session: PulseSession): PulseProblem =
  if session == nil or session.released: return PulseProblem.closed
  if session.permitted: return PulseProblem.none
  session.permitted = true
  if not session.started: session.phase = PulsePhase.allowed
  PulseProblem.none

proc deny*(session: PulseSession): PulseProblem =
  if session == nil or session.released: return PulseProblem.closed
  session.permitted = false
  session.eligible = false
  releaseOwner(session[])
  session.phase = PulsePhase.denied
  PulseProblem.none

proc setEligible*(session: PulseSession, eligible: bool): PulseProblem =
  if session == nil or session.released: return PulseProblem.closed
  if eligible:
    session.eligible = true
    if session.permitted and not session.started: session.phase = PulsePhase.allowed
  else:
    session.eligible = false
    if session.started or session.permitted:
      # Leaving/focus loss terminates this owner and drops pending audio.
      # Resuming requires a new owner, a new allow, and a new start.
      releaseOwner(session[])
      session.phase = PulsePhase.denied
    else:
      session.phase = PulsePhase.denied
  PulseProblem.none

proc failSession(session: PulseSession, problem: PulseProblem): PulseEvent =
  releaseOwner(session[])
  session.phase = PulsePhase.failed
  PulseEvent(kind: PulseEventKind.error, problem: problem)

proc start*(session: PulseSession): PulseEvent =
  if session == nil or session.released:
    return PulseEvent(kind: PulseEventKind.error, problem: PulseProblem.closed)
  if not session.permitted or not session.eligible:
    return PulseEvent(kind: PulseEventKind.error, problem: PulseProblem.notPermitted)
  if session.started:
    return PulseEvent(kind: PulseEventKind.error, problem: PulseProblem.alreadyStarted)
  session.phase = PulsePhase.starting
  session.startedAt = session.clock()
  var problem: PulseProblem
  try: problem = session.source.startCb()
  except Exception: problem = PulseProblem.connectFailed
  if problem != PulseProblem.none:
    return failSession(session, problem)
  session.started = true
  PulseEvent(kind: PulseEventKind.none)

proc poll*(session: PulseSession): seq[PulseEvent] =
  if session == nil or session.released or not session.started: return @[]
  if session.clock() - session.startedAt >= PulseTotalMs:
    return @[failSession(session, PulseProblem.timeout)]
  var data: seq[byte]
  var ready = false
  var problem: PulseProblem
  try: problem = session.source.pollCb(data, ready)
  except Exception: problem = PulseProblem.lost
  if problem != PulseProblem.none:
    return @[failSession(session, problem)]
  if ready and session.phase == PulsePhase.starting:
    session.phase = PulsePhase.capturing
    result.add(PulseEvent(kind: PulseEventKind.started))
  if data.len == 0: return
  var fed: PulseSinkResult
  try: fed = session.sink.feedCb(data)
  except Exception: fed.problem = PulseProblem.sinkFailed
  if fed.problem != PulseProblem.none:
    return @[failSession(session, PulseProblem.sinkFailed)]
  for fact in fed.facts:
    if fact.kind == SpeechFactKind.partial:
      result.add(PulseEvent(kind: PulseEventKind.partial, fact: fact))
    elif fact.kind == SpeechFactKind.final:
      result.add(PulseEvent(kind: PulseEventKind.final, fact: fact))

proc stop*(session: PulseSession): seq[PulseEvent] =
  if session == nil or session.released or not session.started: return @[]
  closeCapture(session[])
  var stopped: PulseSinkResult
  try: stopped = session.sink.stopCb()
  except Exception: stopped.problem = PulseProblem.sinkFailed
  if stopped.problem != PulseProblem.none:
    # A failed sink stop must cancel the still-owned sink/decoder, not
    # discard closures and claim a clean stopped state.
    releaseOwner(session[])
    session.phase = PulsePhase.failed
    return @[PulseEvent(kind: PulseEventKind.error, problem: PulseProblem.sinkFailed)]
  for fact in stopped.facts:
    if fact.kind == SpeechFactKind.final:
      result.add(PulseEvent(kind: PulseEventKind.final, fact: fact))
      break
  if session.source != nil:
    releaseSource(session.source, false)
  if session.sink != nil:
    clearSink(session.sink)
    session.sink.released = true
  session.source = nil
  session.sink = nil
  session.clock = nil
  session.released = true
  session.phase = PulsePhase.stopped

proc cancel*(session: PulseSession): PulseProblem =
  if session == nil or session.released: return PulseProblem.closed
  releaseOwner(session[])
  session.phase = PulsePhase.cancelled
  PulseProblem.none

proc voskSink*(decoder: VoskDecoder): PulseSink =
  PulseSink(
    feedCb: proc(data: openArray[byte]): PulseSinkResult =
      let r = vosk_decoder.feed(decoder, data)
      var facts: seq[SpeechFact]
      if r.problem == VoskProblem.none and r.kind != VoskEventKind.none:
        facts.add(r.fact)
      PulseSinkResult(
        problem: if r.problem == VoskProblem.none: PulseProblem.none else: PulseProblem.sinkFailed,
        facts: facts),
    stopCb: proc(): PulseSinkResult =
      let r = vosk_decoder.stop(decoder)
      var facts: seq[SpeechFact]
      if r.problem == VoskProblem.none and r.kind != VoskEventKind.none:
        facts.add(r.fact)
      PulseSinkResult(
        problem: if r.problem == VoskProblem.none: PulseProblem.none else: PulseProblem.sinkFailed,
        facts: facts),
    cancelCb: proc() = discard vosk_decoder.cancel(decoder))

when defined(leafPulseTesting):
  proc testSource*(startCb: PulseStartCb, pollCb: PulsePollCb,
                   stopCb: PulseStopCb, destroyCb: PulseDestroyCb): PulseSource =
    PulseSource(startCb: startCb, pollCb: pollCb, stopCb: stopCb,
      destroyCb: destroyCb)

  proc testSink*(feedCb: PulseFeedCb, stopCb: PulseSinkStopCb,
                 cancelCb: PulseSinkCancelCb): PulseSink =
    PulseSink(feedCb: feedCb, stopCb: stopCb, cancelCb: cancelCb)

when defined(leafPulseCapture):
  {.compile: "pulse_capture.c".}
  {.passL: "-lpulse".}
  type PulseHandle = pointer
  proc leaf_pulse_new(server, source: cstring, rate, channels, frag: cint): pointer {.importc.}
  proc leaf_pulse_start(handle: pointer): cint {.importc.}
  proc leaf_pulse_poll(handle, buffer: pointer, capacity: cint,
                       bytes, status: ptr cint): cint {.importc.}
  proc leaf_pulse_stop(handle: pointer): cint {.importc.}
  proc leaf_pulse_free(handle: pointer) {.importc.}
  proc leaf_pulse_error(handle: pointer): cstring {.importc.}

  proc openPulseSource*(server, sourceName: string): PulseSource =
    if '\0' in server or '\0' in sourceName:
      return PulseSource(startCb: proc(): PulseProblem = PulseProblem.invalidServer,
        pollCb: proc(data: var seq[byte], ready: var bool): PulseProblem = PulseProblem.invalidServer,
        stopCb: proc() = discard, destroyCb: proc() = discard)
    var handle: pointer = nil
    PulseSource(
      startCb: proc(): PulseProblem =
        if handle == nil:
          handle = leaf_pulse_new(server.cstring, sourceName.cstring,
            cint(PulseSampleRate), cint(PulseChannels), cint(PulseFragBytes))
          if handle == nil: return PulseProblem.invalidServer
        let rc = leaf_pulse_start(handle)
        if rc == 0: PulseProblem.none
        elif rc == -3: PulseProblem.invalidServer
        elif rc == -4: PulseProblem.invalidSource
        else: PulseProblem.connectFailed,
      pollCb: proc(data: var seq[byte], ready: var bool): PulseProblem =
        if handle == nil: return PulseProblem.invalidServer
        if data.len < PulseFragBytes: data.setLen(PulseFragBytes * 4)
        var bytes: cint
        var status: cint
        let rc = leaf_pulse_poll(handle, addr data[0], cint(data.len),
          addr bytes, addr status)
        ready = status == 2
        if rc != 0:
          if status == 3: return PulseProblem.streamFailed
          if status == 4: return PulseProblem.streamEnded
          return PulseProblem.lost
        data.setLen(int(bytes))
        if status == 3: PulseProblem.streamFailed
        elif status == 4: PulseProblem.streamEnded
        else: PulseProblem.none,
      stopCb: proc() =
        if handle != nil: discard leaf_pulse_stop(handle),
      destroyCb: proc() =
        if handle != nil:
          leaf_pulse_free(handle)
          handle = nil)
