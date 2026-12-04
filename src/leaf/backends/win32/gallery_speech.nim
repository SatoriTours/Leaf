## Only this adapter crosses the SAPI C ABI. No native input is opened by probe.
import std/[os,strutils,options,unicode]
import ../../[core,gallery_speech_protocol]
import ./[api,measure]

const header=(currentSourcePath.parentDir/"gallery_speech.h").replace('\\','/')
{.compile:"gallery_speech.c".}
{.passL:"-lole32 -lwinmm".}

const wmSpeechReady* = WM_APP+41
static:
  doAssert ord(SpeechFactKind.final)==2 and ord(SpeechFactKind.streamEnd)==3
  doAssert ord(SpeechProblem.apartment)==8 and ord(SpeechProblem.budget)==11
  doAssert SpeechTextUnits==2048 and SpeechBatchLimit==16

type
  SpeechGate* = proc(cookie,nonce:uint):cint {.cdecl,raises:[].}
  NativeSpeech* {.importc:"LeafSpeech",header:header,incompleteStruct.}=object
  NativeFailure {.importc:"LeafSpeechFailure",header:header,bycopy.}=object
    problem,code:int32
    cleanupCode {.importc:"cleanup_code".}:int32
    retained:int32
  NativeFact {.importc:"LeafSpeechFact",header:header,bycopy.}=object
    kind,confidence:int32
    units:uint16
    text:array[SpeechTextUnits+1,uint16]
  NativeBatch {.importc:"LeafSpeechBatch",header:header,bycopy.}=object
    failure:NativeFailure
    count,more,observed:uint32
    facts:array[SpeechBatchLimit,NativeFact]

proc probe(lang:uint16,pin:WidePtr,outcome:ptr NativeFailure)
  {.importc:"leaf_speech_probe",header:header,cdecl,raises:[].}
proc open(lang:uint16,pin:WidePtr,window:HWND,message:UINT,cookie,nonce:uint,
          gate:SpeechGate,outcome:ptr NativeFailure):ptr NativeSpeech
  {.importc:"leaf_speech_open",header:header,cdecl,raises:[].}
proc read(session:ptr NativeSpeech,batch:ptr NativeBatch)
  {.importc:"leaf_speech_read",header:header,cdecl,raises:[].}
proc close(owner:ptr ptr NativeSpeech,graceful:cint,batch:ptr NativeBatch)
  {.importc:"leaf_speech_close",header:header,cdecl,raises:[].}

func status(value:NativeFailure):SpeechFailure =
  let problem=if value.problem in int32(ord(low(SpeechProblem)))..int32(ord(high(SpeechProblem))):
    SpeechProblem(value.problem) else:SpeechProblem.nativeFailure
  SpeechFailure(problem:problem,code:value.code,cleanupCode:value.cleanupCode,retained:value.retained!=0)

proc speechProbe*(pin:SpeechPin):SpeechFailure =
  let clsid=checkedWide(pin.engineClsid)
  var f:NativeFailure
  probe(pin.locale.nativeLanguage,unsafeAddr clsid[0],addr f)
  status(f)

when defined(leafProtocolProbes):
  {.passC:"-DLEAF_SPEECH_PROTOCOL_PROBES".}
  proc probeTokenFailure(lang:uint16,pin:WidePtr,outcome:ptr NativeFailure)
    {.importc:"leaf_speech_probe_token_failure",header:header,cdecl,raises:[].}
  proc speechTokenFailureForTest*(pin:SpeechPin):SpeechFailure =
    let clsid=checkedWide(pin.engineClsid)
    var f:NativeFailure
    probeTokenFailure(pin.locale.nativeLanguage,unsafeAddr clsid[0],addr f)
    status(f)

  proc probeFailure(code,cleanupCode:int32,outcome:ptr NativeFailure)
    {.importc:"leaf_speech_failure_probe",header:header,cdecl,raises:[].}
  proc probeNoDevice(outcome:ptr NativeFailure)
    {.importc:"leaf_speech_no_device_probe",header:header,cdecl,raises:[].}
  proc speechFailureForTest*(code,cleanupCode:uint32):SpeechFailure =
    var f:NativeFailure
    probeFailure(cast[int32](code),cast[int32](cleanupCode),addr f)
    status(f)
  proc speechNoDeviceForTest*():SpeechFailure =
    var f:NativeFailure
    probeNoDevice(addr f)
    status(f)

  type SpeechCloseProbe* {.importc:"LeafSpeechCloseProbe",header:header,bycopy.}=object
    first,retry,nested:NativeFailure
    keptFirst* {.importc:"kept_first".}:int32
    readableFirst* {.importc:"readable_first".}:int32
    dropsFirst* {.importc:"drops_first".}:int32
    uninitFirst* {.importc:"uninit_first".}:int32
    audioFirst* {.importc:"audio_first".}:int32
    keptRetry* {.importc:"kept_retry".}:int32
    quiet*,detach*,stop*,audio*:int32
    statusCalls* {.importc:"status".}:int32
    drops*,uninit*:int32
  proc runCloseProbe(scenario:uint32,outcome:ptr SpeechCloseProbe)
    {.importc:"leaf_speech_close_probe",header:header,cdecl,raises:[].}
  proc speechCloseProbeForTest*(scenario:uint32):SpeechCloseProbe =
    runCloseProbe(scenario,addr result)
  proc firstFailure*(p:SpeechCloseProbe):SpeechFailure=status(p.first)
  proc retryFailure*(p:SpeechCloseProbe):SpeechFailure=status(p.retry)
  proc nestedFailure*(p:SpeechCloseProbe):SpeechFailure=status(p.nested)

proc speechOpen*(owner:var ptr NativeSpeech,pin:SpeechPin,window:HWND,cookie,nonce:uint,gate:SpeechGate):SpeechFailure =
  if owner!=nil:return SpeechFailure(problem:SpeechProblem.busy)
  let clsid=checkedWide(pin.engineClsid)
  var f:NativeFailure
  owner=open(pin.locale.nativeLanguage,unsafeAddr clsid[0],window,wmSpeechReady,cookie,nonce,gate,addr f)
  result=status(f)
  if owner==nil and result.problem==SpeechProblem.none:result.problem=SpeechProblem.nativeFailure
  if owner!=nil and result.problem!=SpeechProblem.none:result.retained=true

proc decode(batch:ptr NativeBatch):SpeechBatch =
  result.failure=status(batch.failure)
  if result.failure.problem!=SpeechProblem.none:return
  if batch.count>SpeechBatchLimit.uint32:
    return SpeechBatch(failure:SpeechFailure(problem:SpeechProblem.budget))
  result.observed=int(batch.observed)
  result.more=batch.more!=0
  for index in 0..<int(batch.count):
    let f=addr batch.facts[index]
    if f.kind notin 0'i32..3'i32 or f.units>SpeechTextUnits.uint16:
      return SpeechBatch(failure:SpeechFailure(problem:SpeechProblem.budget))
    var fact=SpeechFact(kind:SpeechFactKind(f.kind))
    var i=0
    while i<int(f.units):
      var n=int(f.text[i])
      inc i
      if n in 0xd800..0xdbff and i<int(f.units) and f.text[i] in 0xdc00'u16..0xdfff'u16:
        n=0x10000+((n-0xd800) shl 10)+(int(f.text[i])-0xdc00)
        inc i
      elif n==0 or n in 0xd800..0xdfff:
        return SpeechBatch(failure:SpeechFailure(problem:SpeechProblem.nativeFailure))
      fact.text.add(toUTF8(Rune(n)))
    if f.confidence in -1'i32..1'i32:fact.confidence=some(SpeechConfidence(f.confidence+1))
    if fact.kind notin {SpeechFactKind.partial,SpeechFactKind.final}:fact.confidence=none(SpeechConfidence)
    result.facts.add(fact)

proc speechRead*(owner:ptr NativeSpeech):SpeechBatch =
  var buffer:ref NativeBatch
  new(buffer)
  read(owner,addr buffer[])
  decode(addr buffer[])

proc speechClose*(owner:var ptr NativeSpeech,graceful:bool):SpeechBatch =
  if owner==nil:return
  var buffer:ref NativeBatch
  new(buffer)
  close(addr owner,cint(ord(graceful)),addr buffer[])
  result=decode(addr buffer[])
  result.failure.retained=owner!=nil
