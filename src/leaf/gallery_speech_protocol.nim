## Speech permissions, ownership and receipts independent of the SAPI ABI.
import std/[options,unicode]

type
  SpeechLocale* {.pure.}=enum enUS, zhCN
  SpeechPhase* {.pure.}=enum unavailable, unauthorized, ready, starting, listening,
    stopping, stopped, cancelled, error, closeUnconfirmed
  SpeechAction* {.pure.}=enum allow, revoke, start, stop, cancel, cleanup
  SpeechProblem* {.pure.}=enum none, noPin, engineMissing, pinMismatch, languageMissing,
    noDevice, permissionDenied, busy, apartment, nativeFailure, streamEnded, budget
  SpeechConfidence* {.pure.}=enum low, normal, high
  SpeechPin* = object
    locale*:SpeechLocale
    engineClsid*:string
  SpeechConfig* = object
    enabled*:bool
    pin*:Option[SpeechPin]
  SpeechFailure* = object
    problem*:SpeechProblem
    code*,cleanupCode*:int32
    retained*:bool ## The driver still owns input/its apartment, not success.
  SpeechState* = object
    phase*:SpeechPhase
    permitted*:bool
    generation*:uint64
    failure*:SpeechFailure
  SpeechFactKind* {.pure.}=enum streamStarted, partial, final, streamEnd
  SpeechFact* = object
    kind*:SpeechFactKind
    text*:string
    confidence*:Option[SpeechConfidence]
  SpeechNotice* = object
    state*:SpeechState
    locale*:SpeechLocale
    result*:Option[SpeechFact]
  SpeechBatch* = object
    facts*:seq[SpeechFact]
    more*:bool
    observed*:int
    failure*:SpeechFailure
  SpeechDriver* = object
    probe*:proc(pin:SpeechPin):SpeechFailure {.closure.}
    open*:proc(pin:SpeechPin,generation:uint64):SpeechFailure {.closure.}
    read*:proc():SpeechBatch {.closure.}
    close*:proc(graceful:bool):SpeechBatch {.closure.}
  SpeechSession* = object
    config*:SpeechConfig
    state*:SpeechState
    live*,more*:bool
    used*:int

const
  SpeechBatchLimit* = 16
  SpeechSessionLimit* = 128
  SpeechTextUnits* = 2048
  SpeechTextBytes* = 8192
  SpeechTimeLimitMs* = 30_000

func languageTag*(locale:SpeechLocale):string =
  if locale==SpeechLocale.enUS:"en-US" else:"zh-CN"

func nativeLanguage*(locale:SpeechLocale):uint16 =
  if locale==SpeechLocale.enUS:0x0409'u16 else:0x0804'u16

func desktopToken*(locale:SpeechLocale):string =
  "HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Speech\\Recognizers\\Tokens\\" &
    (if locale==SpeechLocale.enUS:"MS-1033-80-DESK" else:"MS-2052-80-DESK")

func validPin*(pin:SpeechPin):bool =
  let s=pin.engineClsid
  if s.len!=38 or s[0]!='{' or s[^1]!='}':return false
  var nonzero=false
  for i in 1..<s.high:
    if i in [9,14,19,24]:
      if s[i]!='-':return false
    elif s[i] notin {'0'..'9','a'..'f','A'..'F'}:return false
    else:nonzero=nonzero or s[i]!='0'
  nonzero

func validSpeechConfig*(config:SpeechConfig):bool =
  config.pin.isNone or config.pin.get.validPin

func validSpeechFact*(fact:SpeechFact):bool =
  if fact.kind notin {SpeechFactKind.partial,SpeechFactKind.final}:return fact.text.len==0
  if fact.text.len notin 1..SpeechTextBytes or '\0' in fact.text or validateUtf8(fact.text)!= -1:return false
  var units=0
  for rune in fact.text.runes:
    units+=1+ord(int(rune)>0xffff)
    if units>SpeechTextUnits:return false
  true

func receipt(s:SpeechSession,fact=none(SpeechFact)):SpeechNotice =
  SpeechNotice(state:s.state,result:fact,
    locale:(if s.config.pin.isSome:s.config.pin.get.locale else:SpeechLocale.enUS))

func ok(failure:SpeechFailure):bool = failure.problem==SpeechProblem.none

proc advance(s:var SpeechSession) =
  if s.state.generation==high(uint64):
    # Exhaustion is terminal, not a wrapped identity.
    s.state.permitted=false
    s.state.phase=SpeechPhase.error
    s.state.failure=SpeechFailure(problem:SpeechProblem.budget)
  else:inc s.state.generation

proc finish(s:var SpeechSession,driver:SpeechDriver,phase:SpeechPhase,graceful=false,
            failure=SpeechFailure()):seq[SpeechNotice] =
  var first=failure
  let permission=s.state.permitted
  s.state.permitted=false
  var tail:SpeechBatch
  if phase==SpeechPhase.stopped and graceful:s.state.phase=SpeechPhase.stopping
  if s.state.phase==SpeechPhase.stopping:result.add(s.receipt())
  if s.live:
    # Neither stopping the device nor discarding results depends on the
    # caller's response to a status/transcript notification.
    s.live=false
    tail=driver.close(graceful)
    if first.ok:first=tail.failure
    elif not tail.failure.ok and first.cleanupCode==0:
      first.cleanupCode=tail.failure.code
    first.retained=tail.failure.retained
  s.more=false
  if graceful and first.ok and not first.retained:
    let count=max(tail.facts.len,tail.observed)
    if tail.more or count>SpeechBatchLimit or s.used+count>SpeechSessionLimit:
      first=SpeechFailure(problem:SpeechProblem.budget)
    else:
      for f in tail.facts:
        if not f.validSpeechFact:
          first=SpeechFailure(problem:SpeechProblem.budget)
          break
        if f.kind==SpeechFactKind.final:result.add(s.receipt(some(f)))
  if not graceful or not first.ok or first.retained:
    result.setLen(0)
    s.advance()
  s.state.failure=first
  s.state.phase=if first.retained:SpeechPhase.closeUnconfirmed
    elif first.ok:phase else:SpeechPhase.error
  s.state.permitted=permission and first.ok and not first.retained
  result.add(s.receipt())

proc configureSpeech*(s:var SpeechSession,config:SpeechConfig,driver:SpeechDriver):seq[SpeechNotice] =
  if s.state.failure.retained:
    s.config=config
    return
  if config==s.config and s.state.generation!=0:return
  s.state.permitted=false
  s.config=config
  result=s.finish(driver,SpeechPhase.unavailable)
  if not s.state.failure.ok:return
  let problem=if not config.enabled or config.pin.isNone:SpeechFailure(problem:SpeechProblem.noPin)
    elif not config.validSpeechConfig:SpeechFailure(problem:SpeechProblem.pinMismatch)
    else:driver.probe(config.pin.get)
  s.state.failure=problem
  s.state.phase=if problem.ok:SpeechPhase.unauthorized else:SpeechPhase.unavailable
  result= @[s.receipt()]

proc loseSpeechEligibility*(s:var SpeechSession,driver:SpeechDriver):seq[SpeechNotice] =
  if s.live or s.state.permitted:
    s.state.permitted=false
    s.finish(driver,SpeechPhase.cancelled)
  else: @[]

proc limitSpeech*(s:var SpeechSession,driver:SpeechDriver):seq[SpeechNotice] =
  if s.live:s.finish(driver,SpeechPhase.error,failure=SpeechFailure(problem:SpeechProblem.budget))
  else: @[]

proc speechCommand*(s:var SpeechSession,action:SpeechAction,eligible:bool,driver:SpeechDriver):seq[SpeechNotice] =
  if s.state.failure.retained:
    if action!=SpeechAction.cleanup:return
    let retry=driver.close(false)
    if retry.failure.retained:
      if s.state.failure.cleanupCode==0:s.state.failure.cleanupCode=retry.failure.code
    else:
      s.state.failure=retry.failure
      s.state.phase=if not retry.failure.ok:SpeechPhase.error
        elif s.config.enabled and s.config.pin.isSome:SpeechPhase.unauthorized
        else:SpeechPhase.unavailable
    return @[s.receipt()]
  case action
  of SpeechAction.cleanup:discard # There is no lease to retry.
  of SpeechAction.revoke:
    if not s.state.permitted and not s.live:return
    s.state.permitted=false
    result=s.finish(driver,SpeechPhase.unauthorized)
  of SpeechAction.cancel:
    if s.live or s.state.phase==SpeechPhase.stopped:
      result=s.finish(driver,SpeechPhase.cancelled)
  of SpeechAction.stop:
    if not s.live:return
    if not eligible:result=s.loseSpeechEligibility(driver)
    else:result=s.finish(driver,SpeechPhase.stopped,graceful=true)
  of SpeechAction.allow:
    if not eligible or s.live or s.state.permitted or not s.config.enabled or
        s.config.pin.isNone or not s.config.validSpeechConfig:return
    # Recheck metadata on a fresh permission gesture (e.g. newly plugged device).
    s.state.failure=driver.probe(s.config.pin.get)
    s.state.permitted=s.state.failure.ok
    s.state.phase=if s.state.permitted:SpeechPhase.ready else:SpeechPhase.unavailable
    result.add(s.receipt())
  of SpeechAction.start:
    if not eligible or s.live or not s.state.permitted or not s.config.enabled or
        s.config.pin.isNone or not s.config.validSpeechConfig or
        s.state.generation==high(uint64):return
    s.advance()
    s.used=0
    s.more=false
    s.state.failure=SpeechFailure()
    s.state.phase=SpeechPhase.starting
    result.add(s.receipt())
    let failure=driver.open(s.config.pin.get,s.state.generation)
    if failure.ok and not failure.retained:
      s.live=true
    else:
      if failure.retained:
        s.advance()
        s.state.permitted=false
        s.state.phase=SpeechPhase.closeUnconfirmed
        result.setLen(0)
      else:s.state.phase=SpeechPhase.error
      s.state.failure=failure
      result.add(s.receipt())

proc consumeSpeech*(s:var SpeechSession,generation:uint64,eligible:bool,driver:SpeechDriver):seq[SpeechNotice] =
  if not s.live or generation!=s.state.generation:return
  if not eligible:return s.loseSpeechEligibility(driver)
  let batch=driver.read()
  if not batch.failure.ok:return s.finish(driver,SpeechPhase.error,failure=batch.failure)
  let count=max(batch.facts.len,batch.observed)
  if count>SpeechBatchLimit or s.used+count>SpeechSessionLimit:
    return s.limitSpeech(driver)
  s.more=batch.more
  s.used+=count
  for f in batch.facts:
    if not f.validSpeechFact:return s.limitSpeech(driver)
    case f.kind
    of SpeechFactKind.streamStarted:
      if s.state.phase==SpeechPhase.starting:
        s.state.phase=SpeechPhase.listening
        result.add(s.receipt())
    of SpeechFactKind.partial,SpeechFactKind.final:
      if s.state.phase==SpeechPhase.listening:result.add(s.receipt(some(f)))
    of SpeechFactKind.streamEnd:
      result.add(s.finish(driver,SpeechPhase.stopped,graceful=true))
      break
