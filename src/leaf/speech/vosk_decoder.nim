## Reusable Vosk offline decoding core. The deployment chooses an explicit
## library and model path; this module never scans, downloads, installs or
## opens a microphone. The C ABI is gated because no trusted local Vosk header
## is available: `VoskGate.confirmed` must be set by an integrator that has
## verified the narrow symbol set below against its deployed Vosk build.
##
## Ownership is a private ref-counted owner. ORC calls `=destroy` when the last
## VoskDecoder reference disappears; explicit stop/cancel and that destructor
## share one idempotent, reverse-order, non-throwing release path. The public
## decoder has no writable config, backend, rate or native handle.
import std/[dynlib, json, os]
import ../gallery_speech_protocol

const
  VoskRequiredSymbols* = [
    "vosk_model_new", "vosk_model_free",
    "vosk_recognizer_new", "vosk_recognizer_free",
    "vosk_recognizer_accept_waveform",
    "vosk_recognizer_result", "vosk_recognizer_partial_result",
    "vosk_recognizer_final_result"]
  VoskChunkSeconds = 1
  VoskTotalSeconds = 30

type
  VoskProblem* {.pure.} = enum
    none, abiUnconfirmed, pathInvalid, libraryMissing, symbolMissing, modelMissing,
    modelLoadFailed, recognizerFailed, busy, closed, pcmEmpty, pcmOdd, pcmChunk,
    pcmBudget, sampleRateInvalid, jsonMissing, jsonInvalid, jsonEmpty, textBudget,
    recognizerFailure
  VoskGate* = object
    confirmed*: bool
  VoskConfig* = object
    libraryPath*, modelPath*: string
    sampleRate*: int
    gate*: VoskGate
  VoskBackendBase = object
    openModel*: proc(path: cstring): pointer {.closure.}
    freeModel*: proc(model: pointer) {.closure.}
    newRecognizer*: proc(model: pointer, sampleRate: cfloat): pointer {.closure.}
    freeRecognizer*: proc(recognizer: pointer) {.closure.}
    accept*: proc(recognizer: pointer, data: pointer, length: cint): cint {.closure.}
    result*: proc(recognizer: pointer): cstring {.closure.}
    partial*: proc(recognizer: pointer): cstring {.closure.}
    finalResult*: proc(recognizer: pointer): cstring {.closure.}
    unload*: proc() {.closure.}

when defined(leafVoskTesting):
  type VoskBackend* = VoskBackendBase
else:
  type VoskBackend = VoskBackendBase

type
  VoskEventKind* {.pure.} = enum none, partial, final
  VoskText* = object
    problem*: VoskProblem
    kind*: SpeechFactKind
    fact*: SpeechFact
  VoskResult* = object
    problem*: VoskProblem
    kind*: VoskEventKind
    fact*: SpeechFact
  VoskOwner = object
    backend: VoskBackend
    model, recognizer: pointer
    opened, released: bool
    negotiatedRate, maxChunkBytes, maxTotalBytes: int
    lastPartial: string
    fedBytes: int
  VoskDecoder* = ref VoskOwner

proc validPath(path: string): bool =
  path.len > 0 and '\0' notin path and isAbsolute(path)

proc pcmReason*(pcm: openArray[byte], sampleRate: int): VoskProblem =
  if sampleRate notin 8000..48000: return sampleRateInvalid
  if pcm.len == 0: return pcmEmpty
  if pcm.len mod 2 != 0: return pcmOdd
  if pcm.len > sampleRate * 2 * VoskChunkSeconds: return pcmChunk
  none

proc factFromJson(text: string, kind: SpeechFactKind): VoskText =
  result = VoskText(kind: kind, fact: SpeechFact(kind: kind, text: text))
  if text.len == 0: result.problem = jsonEmpty
  elif not validSpeechFact(result.fact): result.problem = textBudget
  else: result.problem = none

proc parseVoskText*(raw: string, kind: SpeechFactKind): VoskText =
  if kind notin {SpeechFactKind.partial, SpeechFactKind.final}:
    return VoskText(problem: jsonInvalid, kind: kind)
  if raw.len == 0 or raw.len > SpeechTextBytes * 4:
    return VoskText(problem: if raw.len == 0: jsonInvalid else: textBudget, kind: kind)
  var data: JsonNode
  try: data = parseJson(raw)
  except CatchableError: return VoskText(problem: jsonInvalid, kind: kind)
  if data.kind != JObject: return VoskText(problem: jsonInvalid, kind: kind)
  let key = if kind == SpeechFactKind.partial: "partial" else: "text"
  if not data.hasKey(key) or data[key].kind != JString:
    return VoskText(problem: jsonInvalid, kind: kind)
  factFromJson(data[key].getStr, kind)

proc nativeText(raw: cstring, kind: SpeechFactKind): VoskText =
  if raw == nil or ($raw).len == 0:
    return VoskText(problem: jsonMissing, kind: kind)
  parseVoskText($raw, kind)

proc dropBackend(backend: VoskBackend) =
  if backend.unload != nil:
    try: backend.unload()
    except CatchableError: discard

proc releaseOwner(owner: var VoskOwner) =
  # Explicit stop/cancel and the final-reference destructor share this path.
  if owner.released: return
  owner.released = true
  if owner.recognizer != nil and owner.backend.freeRecognizer != nil:
    try: owner.backend.freeRecognizer(owner.recognizer)
    except CatchableError: discard
  owner.recognizer = nil
  if owner.model != nil and owner.backend.freeModel != nil:
    try: owner.backend.freeModel(owner.model)
    except CatchableError: discard
  owner.model = nil
  if owner.backend.unload != nil:
    try: owner.backend.unload()
    except CatchableError: discard
  owner.backend = default(VoskBackend)
  owner.opened = false
  reset(owner.lastPartial)

proc `=destroy`(owner: var VoskOwner) =
  # ORC invokes this at last-reference death. Never raise from here.
  try: releaseOwner(owner)
  except Exception: discard

proc release(decoder: VoskDecoder) =
  if decoder != nil: releaseOwner(decoder[])

proc loadBackend(config: VoskConfig, backend: var VoskBackend): VoskProblem =
  if not config.gate.confirmed: return abiUnconfirmed
  if not validPath(config.libraryPath) or not validPath(config.modelPath):
    return pathInvalid
  if config.sampleRate notin 8000..48000: return sampleRateInvalid
  if not fileExists(config.libraryPath): return libraryMissing
  if not dirExists(config.modelPath): return modelMissing
  var handle: LibHandle
  try: handle = loadLib(config.libraryPath)
  except CatchableError: return libraryMissing
  if handle == nil: return libraryMissing
  var addresses: seq[pointer]
  for name in VoskRequiredSymbols:
    let address = symAddr(handle, cstring(name))
    if address == nil:
      unloadLib(handle)
      return symbolMissing
    addresses.add(address)
  let modelNew = cast[proc(path: cstring): pointer {.cdecl.}](addresses[0])
  let modelFree = cast[proc(model: pointer) {.cdecl.}](addresses[1])
  let recNew = cast[proc(model: pointer, sampleRate: cfloat): pointer {.cdecl.}](addresses[2])
  let recFree = cast[proc(recognizer: pointer) {.cdecl.}](addresses[3])
  let acceptRaw = cast[proc(recognizer: pointer, data: pointer, length: cint): cint {.cdecl.}](addresses[4])
  let resultRaw = cast[proc(recognizer: pointer): cstring {.cdecl.}](addresses[5])
  let partialRaw = cast[proc(recognizer: pointer): cstring {.cdecl.}](addresses[6])
  let finalRaw = cast[proc(recognizer: pointer): cstring {.cdecl.}](addresses[7])
  backend = VoskBackend(
    openModel: proc(path: cstring): pointer = modelNew(path),
    freeModel: proc(model: pointer) = modelFree(model),
    newRecognizer: proc(model: pointer, sampleRate: cfloat): pointer = recNew(model, sampleRate),
    freeRecognizer: proc(recognizer: pointer) = recFree(recognizer),
    accept: proc(recognizer: pointer, data: pointer, length: cint): cint = acceptRaw(recognizer, data, length),
    result: proc(recognizer: pointer): cstring = resultRaw(recognizer),
    partial: proc(recognizer: pointer): cstring = partialRaw(recognizer),
    finalResult: proc(recognizer: pointer): cstring = finalRaw(recognizer),
    unload: proc() = unloadLib(handle))
  none

proc newOwner(config: VoskConfig, backend: VoskBackend): VoskDecoder =
  new(result)
  result.backend = backend
  result.negotiatedRate = config.sampleRate
  result.maxChunkBytes = config.sampleRate * 2 * VoskChunkSeconds
  result.maxTotalBytes = config.sampleRate * 2 * VoskTotalSeconds

proc initOwner(config: VoskConfig, backend: VoskBackend,
               decoder: var VoskDecoder): VoskProblem =
  if decoder != nil and decoder.opened: return busy
  if not config.gate.confirmed:
    dropBackend(backend); decoder = nil; return abiUnconfirmed
  if config.sampleRate notin 8000..48000:
    dropBackend(backend); decoder = nil; return sampleRateInvalid
  if not validPath(config.libraryPath) or not validPath(config.modelPath):
    dropBackend(backend); decoder = nil; return pathInvalid
  if not dirExists(config.modelPath):
    dropBackend(backend); decoder = nil; return modelMissing
  var fresh = newOwner(config, backend)
  fresh.model = backend.openModel(config.modelPath.cstring)
  if fresh.model == nil:
    releaseOwner(fresh[])
    decoder = nil
    return modelLoadFailed
  fresh.recognizer = backend.newRecognizer(fresh.model, cfloat(fresh.negotiatedRate))
  if fresh.recognizer == nil:
    releaseOwner(fresh[])
    decoder = nil
    return recognizerFailed
  fresh.opened = true
  decoder = fresh
  none

proc openVoskDecoder*(config: VoskConfig, decoder: var VoskDecoder): VoskProblem =
  if decoder != nil and decoder.opened: return busy
  var backend: VoskBackend
  result = loadBackend(config, backend)
  if result != none: return
  result = initOwner(config, backend, decoder)
  if result != none: decoder = nil

when defined(leafVoskTesting):
  ## One-shot test injection. The same backend lease cannot be handed to two
  ## owners, and the lease is claimed even if initialization fails.
  type VoskTestLease* = ref object
    backend: VoskBackend
    claimed: bool

  proc testLease*(backend: VoskBackend): VoskTestLease =
    new(result)
    result.backend = backend

  proc openWithBackend*(config: VoskConfig, lease: VoskTestLease,
                        decoder: var VoskDecoder): VoskProblem =
    if lease == nil or lease.claimed: return busy
    if decoder != nil and decoder.opened: return busy
    lease.claimed = true
    result = initOwner(config, lease.backend, decoder)
    if result != none: decoder = nil

proc failClosed(decoder: VoskDecoder, problem: VoskProblem): VoskResult =
  release(decoder)
  VoskResult(problem: problem)

proc feed*(decoder: VoskDecoder, pcm: openArray[byte]): VoskResult =
  if decoder == nil or not decoder.opened or decoder.released:
    return VoskResult(problem: closed)
  if pcm.len > decoder.maxChunkBytes:
    return VoskResult(problem: pcmChunk)
  if decoder.fedBytes + pcm.len > decoder.maxTotalBytes:
    return VoskResult(problem: pcmBudget)
  let problem = pcmReason(pcm, decoder.negotiatedRate)
  if problem != none: return VoskResult(problem: problem)
  let status = decoder.backend.accept(decoder.recognizer,
    cast[pointer](unsafeAddr pcm[0]), cint(pcm.len))
  if status < 0 or status > 1:
    return failClosed(decoder, recognizerFailure)
  decoder.fedBytes += pcm.len
  if status == 1:
    decoder.lastPartial.setLen(0)
    let raw = decoder.backend.result(decoder.recognizer)
    let text = nativeText(raw, SpeechFactKind.final)
    if text.problem == jsonEmpty: return VoskResult(problem: none)
    if text.problem != none: return failClosed(decoder, text.problem)
    return VoskResult(problem: none, kind: VoskEventKind.final, fact: text.fact)
  let raw = decoder.backend.partial(decoder.recognizer)
  let text = nativeText(raw, SpeechFactKind.partial)
  if text.problem == jsonEmpty: return VoskResult(problem: none)
  if text.problem != none: return failClosed(decoder, text.problem)
  if text.fact.text == decoder.lastPartial: return VoskResult(problem: none)
  decoder.lastPartial = text.fact.text
  VoskResult(problem: none, kind: VoskEventKind.partial, fact: text.fact)

proc stop*(decoder: VoskDecoder): VoskResult =
  if decoder == nil or not decoder.opened or decoder.released:
    return VoskResult(problem: closed)
  let raw = decoder.backend.finalResult(decoder.recognizer)
  let text = nativeText(raw, SpeechFactKind.final)
  var outcome = VoskResult(problem: none)
  if text.problem == none:
    outcome = VoskResult(problem: none, kind: VoskEventKind.final, fact: text.fact)
  elif text.problem != jsonEmpty:
    outcome = VoskResult(problem: text.problem)
  release(decoder)
  outcome

proc cancel*(decoder: VoskDecoder): VoskResult =
  if decoder == nil or not decoder.opened or decoder.released:
    return VoskResult(problem: closed)
  release(decoder)
  VoskResult(problem: none)
