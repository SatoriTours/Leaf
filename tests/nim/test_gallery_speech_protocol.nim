import std/[options,unittest,sequtils]
import leaf/gallery_speech_protocol

const pin=SpeechPin(locale:SpeechLocale.enUS,engineClsid:"{11111111-2222-3333-4444-555555555555}")
let enabled=SpeechConfig(enabled:true,pin:some(pin))

suite "P8d speech ownership":
  test "configure and independent consent never open; a genuine stream event alone starts listening":
    var opens,reads:int
    proc opening(_:SpeechPin,g:uint64):SpeechFailure =
      inc opens
    proc reading():SpeechBatch =
      inc reads
      SpeechBatch(facts: @[SpeechFact(kind:SpeechFactKind.streamStarted)])
    let ops=SpeechDriver(probe:proc(_:SpeechPin):SpeechFailure=SpeechFailure(),
      open:opening,read:reading,close:proc(_:bool):SpeechBatch=SpeechBatch())
    var s:SpeechSession
    discard s.configureSpeech(enabled,ops)
    check s.state.phase==SpeechPhase.unauthorized
    discard s.speechCommand(SpeechAction.start,true,ops)
    discard s.speechCommand(SpeechAction.allow,true,ops)
    check opens==0 and s.state.phase==SpeechPhase.ready
    discard s.speechCommand(SpeechAction.start,false,ops)
    check opens==0
    discard s.speechCommand(SpeechAction.start,true,ops)
    discard s.speechCommand(SpeechAction.start,true,ops)
    check opens==1 and s.state.phase==SpeechPhase.starting
    discard s.consumeSpeech(s.state.generation+1,true,ops)
    check reads==0
    discard s.consumeSpeech(s.state.generation,true,ops)
    check reads==1 and s.state.phase==SpeechPhase.listening

  test "cancel closes once, discards its tail, and ignores old replies even if later started":
    var closed,read:int
    proc reading():SpeechBatch =
      inc read
    proc closing(graceful:bool):SpeechBatch =
      inc closed
      SpeechBatch(facts: @[SpeechFact(kind:SpeechFactKind.final,text:"opaque")])
    let ops=SpeechDriver(probe:proc(_:SpeechPin):SpeechFailure=SpeechFailure(),
      open:proc(_:SpeechPin,g:uint64):SpeechFailure=SpeechFailure(),read:reading,close:closing)
    var s:SpeechSession
    discard s.configureSpeech(enabled,ops);discard s.speechCommand(SpeechAction.allow,true,ops)
    discard s.speechCommand(SpeechAction.start,true,ops)
    let old=s.state.generation
    let outbox=s.speechCommand(SpeechAction.cancel,true,ops)
    check closed==1 and s.state.phase==SpeechPhase.cancelled and outbox.allIt(it.result.isNone)
    discard s.speechCommand(SpeechAction.start,true,ops)
    discard s.consumeSpeech(old,true,ops)
    check read==0

  test "graceful Stop reports only already formed finals, while owner loss revokes consent":
    var ended:seq[bool]
    proc closing(graceful:bool):SpeechBatch =
      ended.add(graceful)
      SpeechBatch(facts: @[SpeechFact(kind:SpeechFactKind.partial,text:"暂"),
        SpeechFact(kind:SpeechFactKind.final,text:"形成",confidence:some(SpeechConfidence.high))])
    let ops=SpeechDriver(probe:proc(_:SpeechPin):SpeechFailure=SpeechFailure(),
      open:proc(_:SpeechPin,g:uint64):SpeechFailure=SpeechFailure(),close:closing)
    var s:SpeechSession
    discard s.configureSpeech(enabled,ops);discard s.speechCommand(SpeechAction.allow,true,ops)
    discard s.speechCommand(SpeechAction.start,true,ops)
    let stopped=s.speechCommand(SpeechAction.stop,true,ops)
    check not s.live and ended== @[true]
    check stopped.mapIt(it.state.phase)== @[SpeechPhase.stopping,SpeechPhase.stopping,SpeechPhase.stopped]
    check stopped.filterIt(it.result.isSome).mapIt(it.result.get.text)== @["形成"]
    discard s.speechCommand(SpeechAction.start,true,ops)
    let hidden=s.loseSpeechEligibility(ops)
    check ended== @[true,false] and hidden.allIt(it.result.isNone)
    check not s.live and not s.state.permitted
    discard s.speechCommand(SpeechAction.start,true,ops)
    check not s.live

  test "unsupported pins and OS permission are separate from consent; failures keep the diagnostics":
    var probes,opens:int
    proc probe(_:SpeechPin):SpeechFailure =
      inc probes
      SpeechFailure()
    proc opening(_:SpeechPin,g:uint64):SpeechFailure =
      inc opens
      SpeechFailure(problem:SpeechProblem.permissionDenied,code:cast[int32](0x80070005'u32),
        cleanupCode:cast[int32](0x80004005'u32))
    let ops=SpeechDriver(probe:probe,open:opening)
    var s:SpeechSession
    discard s.configureSpeech(SpeechConfig(),ops)
    discard s.speechCommand(SpeechAction.allow,true,ops)
    check s.state.failure.problem==SpeechProblem.noPin and probes==0 and opens==0
    discard s.configureSpeech(enabled,ops)
    discard s.speechCommand(SpeechAction.allow,true,ops)
    discard s.speechCommand(SpeechAction.start,true,ops)
    check probes==2 and opens==1 and s.state.phase==SpeechPhase.error and not s.live
    check s.state.failure.problem==SpeechProblem.permissionDenied and s.state.failure.cleanupCode!=0

  test "fact and raw event budgets close safely; later native events are not read":
    for tooMuch in [false,true]:
      var closes,reads:int
      proc reading():SpeechBatch =
        inc reads
        if tooMuch:SpeechBatch(observed:SpeechBatchLimit+1,more:true)
        else:SpeechBatch(facts: @[SpeechFact(kind:SpeechFactKind.final,text:"\0")])
      proc closing(graceful:bool):SpeechBatch =
        inc closes
        SpeechBatch(failure:SpeechFailure(problem:SpeechProblem.nativeFailure,code: -27))
      let ops=SpeechDriver(probe:proc(_:SpeechPin):SpeechFailure=SpeechFailure(),
        open:proc(_:SpeechPin,g:uint64):SpeechFailure=SpeechFailure(),read:reading,close:closing)
      var s:SpeechSession
      discard s.configureSpeech(enabled,ops);discard s.speechCommand(SpeechAction.allow,true,ops)
      discard s.speechCommand(SpeechAction.start,true,ops)
      let old=s.state.generation
      let notices=s.consumeSpeech(old,true,ops)
      check notices.len==1 and notices[0].result.isNone
      check s.state.failure.problem==SpeechProblem.budget and s.state.failure.cleanupCode== -27 and closes==1
      discard s.consumeSpeech(old,true,ops)
      check reads==1 and not s.live

  test "a release failure must revoke permission and prohibit another capture":
    for reason in [SpeechAction.stop,SpeechAction.cancel,SpeechAction.revoke,SpeechAction.start]:
      var opens,closes,reads:int
      var confirm=false
      proc opening(p:SpeechPin,g:uint64):SpeechFailure =
        inc opens
        if reason==SpeechAction.start and opens==1:
          return SpeechFailure(problem:SpeechProblem.permissionDenied,code: -61,cleanupCode: -62,retained:true)
      proc closing(graceful:bool):SpeechBatch =
        inc closes
        if not confirm:
          return SpeechBatch(failure:SpeechFailure(problem:SpeechProblem.nativeFailure,code: -71,
            cleanupCode: -72,retained:true),facts: @[SpeechFact(kind:SpeechFactKind.final,text:"must be ignored")])
        SpeechBatch()
      proc reading():SpeechBatch=inc reads
      let ops=SpeechDriver(probe:proc(_:SpeechPin):SpeechFailure=SpeechFailure(),open:opening,read:reading,close:closing)
      var s:SpeechSession
      discard s.configureSpeech(enabled,ops)
      discard s.speechCommand(SpeechAction.allow,true,ops)
      let starting=s.speechCommand(SpeechAction.start,true,ops)
      let old=s.state.generation
      let notices=if reason==SpeechAction.start:starting else:s.speechCommand(reason,true,ops)
      let attempts=ord(reason!=SpeechAction.start)
      check closes==attempts and not s.state.permitted
      check notices.len==1 and notices[0].result.isNone and s.state.phase==SpeechPhase.closeUnconfirmed
      let first=s.state.failure
      discard s.consumeSpeech(old,true,ops)
      discard s.loseSpeechEligibility(ops)
      discard s.configureSpeech(SpeechConfig(),ops)
      discard s.configureSpeech(enabled,ops)
      discard s.speechCommand(SpeechAction.allow,true,ops)
      discard s.speechCommand(SpeechAction.start,true,ops)
      check opens==1 and reads==0 and closes==attempts and not s.live
      discard s.speechCommand(SpeechAction.cleanup,true,ops)
      check closes==attempts+1 and s.state.failure==first
      confirm=true
      discard s.speechCommand(SpeechAction.cleanup,true,ops)
      discard s.speechCommand(SpeechAction.cleanup,true,ops)
      check closes==attempts+2 and not s.state.failure.retained
      check s.state.phase==SpeechPhase.unauthorized and not s.state.permitted
      discard s.speechCommand(SpeechAction.start,true,ops)
      check opens==1
      discard s.speechCommand(SpeechAction.allow,true,ops)
      discard s.speechCommand(SpeechAction.start,true,ops)
      check opens==2 and s.live

  test "owner loss and deadline keep the unresolved lease rather than reporting stopped":
    for expired in [false,true]:
      var closes=0
      proc closing(graceful:bool):SpeechBatch =
        inc closes
        SpeechBatch(failure:SpeechFailure(problem:SpeechProblem.nativeFailure,code: -51,retained:true))
      let ops=SpeechDriver(probe:proc(_:SpeechPin):SpeechFailure=SpeechFailure(),
        open:proc(_:SpeechPin,g:uint64):SpeechFailure=SpeechFailure(),close:closing)
      var s:SpeechSession
      discard s.configureSpeech(enabled,ops)
      discard s.speechCommand(SpeechAction.allow,true,ops)
      discard s.speechCommand(SpeechAction.start,true,ops)
      if expired:discard s.limitSpeech(ops)
      else:discard s.loseSpeechEligibility(ops)
      check s.state.phase==SpeechPhase.closeUnconfirmed and s.state.failure.retained
      check not s.state.permitted and closes==1
      discard s.loseSpeechEligibility(ops)
      discard s.limitSpeech(ops)
      check closes==1
