{.define: leafVoskTesting.}
import std/[unittest, os, tempfiles, strutils]
import leaf/gallery_speech_protocol
import leaf/speech/vosk_decoder

static:
  doAssert not compiles(block:
    var d: VoskDecoder
    d.config.sampleRate = 48000)
  doAssert not compiles(block:
    var d: VoskDecoder
    d.negotiatedRate = 48000)

proc tempDirFile(file: string): string =
  let d = createTempDir("leaf-vosk-", "")
  if file.len > 0: writeFile(d / file, "x")
  d

suite "Vosk decoder core":
  test "requires confirmed ABI and explicit absolute paths":
    var d: VoskDecoder
    check openVoskDecoder(VoskConfig(libraryPath: "/missing/libvosk.so",
      modelPath: "/missing/model", sampleRate: 16000,
      gate: VoskGate(confirmed: false)), d) == abiUnconfirmed
    check openVoskDecoder(VoskConfig(libraryPath: "/missing/libvosk.so",
      modelPath: "/missing/model", sampleRate: 16000,
      gate: VoskGate(confirmed: true)), d) == libraryMissing
    let lib = tempDirFile("libvosk.so")
    check openVoskDecoder(VoskConfig(libraryPath: lib / "libvosk.so",
      modelPath: "/missing/model", sampleRate: 16000,
      gate: VoskGate(confirmed: true)), d) == modelMissing
    check openVoskDecoder(VoskConfig(libraryPath: "relative/libvosk.so",
      modelPath: "/tmp/model", sampleRate: 16000,
      gate: VoskGate(confirmed: true)), d) == pathInvalid
    check openVoskDecoder(VoskConfig(libraryPath: "/tmp/lib" & '\0' & ".so",
      modelPath: "/tmp/model", sampleRate: 16000,
      gate: VoskGate(confirmed: true)), d) == pathInvalid
    check openVoskDecoder(VoskConfig(libraryPath: "/tmp/lib.so",
      modelPath: "/tmp/model" & '\0', sampleRate: 16000,
      gate: VoskGate(confirmed: true)), d) == pathInvalid
    let bad = tempDirFile("not-a-library")
    let model = tempDirFile("")
    check openVoskDecoder(VoskConfig(libraryPath: bad / "not-a-library",
      modelPath: model, sampleRate: 16000,
      gate: VoskGate(confirmed: true)), d) == libraryMissing
    check "vosk_set_log_level" notin VoskRequiredSymbols
    check VoskRequiredSymbols.len == 8

  test "PCM is bounded and even":
    check pcmReason(newSeq[byte](0), 16000) == pcmEmpty
    check pcmReason(@[1'u8], 16000) == pcmOdd
    check pcmReason(@[1'u8, 2'u8], 0) == sampleRateInvalid
    check pcmReason(@[1'u8, 2'u8], 48000) == VoskProblem.none
    check pcmReason(newSeq[byte](16000 * 2 + 2), 16000) == pcmChunk
    check pcmReason(newSeq[byte](48000 * 2 * 30), 48000) == pcmChunk

  test "48k total budget is thirty seconds":
    let modelDir = tempDirFile("")
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = discard,
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = discard,
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
      partial: proc(rec: pointer): cstring = cstring("{\"partial\":\"\"}"),
      unload: proc() = discard)
    var d: VoskDecoder
    check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
      modelPath: modelDir, sampleRate: 48000,
      gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
    for i in 0..<30:
      check feed(d, newSeq[byte](48000 * 2)).problem == VoskProblem.none
    check feed(d, @[1'u8, 2'u8]).problem == pcmBudget
    check cancel(d).problem == VoskProblem.none

  test "partial/final JSON is parsed with SpeechFact bounds":
    var r = parseVoskText("{\"partial\":\"你好\"}", partial)
    check r.problem == VoskProblem.none
    check r.fact.text == "你好" and r.fact.kind == partial
    r = parseVoskText("{\"text\":\"hello 世界\"}", final)
    check r.problem == VoskProblem.none and r.fact.kind == final and r.fact.text == "hello 世界"
    check parseVoskText("not json", partial).problem == jsonInvalid
    check parseVoskText("{}", partial).problem == jsonInvalid
    check parseVoskText("{\"partial\":\"\"}", partial).problem == jsonEmpty
    check parseVoskText("{\"partial\":\"a\\u0000b\"}", partial).problem == textBudget
    check parseVoskText("{\"partial\":\"" & repeat("a", SpeechTextBytes + 1) & "\"}", partial).problem == textBudget
    check parseVoskText("{\"partial\":\"" & chr(255) & "\"}", partial).problem == textBudget

  test "accept 0 -> 1 -> 0 -> stop keeps two segments":
    let modelDir = tempDirFile("")
    var statuses = @[0, 1, 0]
    var index = 0
    var partialText = ""
    var partialCalls = 0
    var resultCalls = 0
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = discard,
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = discard,
      accept: proc(rec: pointer, data: pointer, length: cint): cint =
        let status = statuses[index]
        inc index
        if status == 0: partialText = "{\"partial\":\"p" & $index & "\"}"
        cint(status),
      result: proc(rec: pointer): cstring =
        inc resultCalls
        cstring("{\"text\":\"one\"}"),
      partial: proc(rec: pointer): cstring =
        inc partialCalls
        cstring(partialText),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"two\"}"),
      unload: proc() = discard)
    var d: VoskDecoder
    check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
      modelPath: modelDir, sampleRate: 16000,
      gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
    var r: VoskResult = feed(d, @[1'u8, 2'u8])
    check r.problem == VoskProblem.none and r.kind == VoskEventKind.partial and r.fact.text == "p1"
    r = feed(d, @[1'u8, 2'u8])
    check r.problem == VoskProblem.none and r.kind == VoskEventKind.final and r.fact.text == "one"
    check resultCalls == 1 and partialCalls == 1
    r = feed(d, @[1'u8, 2'u8])
    check r.problem == VoskProblem.none and r.kind == VoskEventKind.partial and r.fact.text == "p3"
    r = stop(d)
    check r.problem == VoskProblem.none and r.kind == VoskEventKind.final and r.fact.text == "two"
    check resultCalls == 1
    check stop(d).problem == closed

  test "negative accept closes the native run":
    let modelDir = tempDirFile("")
    var order: seq[string]
    var partialCalls = 0
    var resultCalls = 0
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      accept: proc(rec: pointer, data: pointer, length: cint): cint = -1,
      result: proc(rec: pointer): cstring = (inc resultCalls; cstring("{\"text\":\"bad\"}")),
      partial: proc(rec: pointer): cstring = (inc partialCalls; cstring("{\"partial\":\"bad\"}")),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"bad\"}"),
      unload: proc() = order.add("library"))
    var d: VoskDecoder
    check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
      modelPath: modelDir, sampleRate: 16000,
      gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
    let r = feed(d, @[1'u8, 2'u8])
    check r.problem == recognizerFailure
    check order == @["recognizer", "model", "library"]
    check feed(d, @[1'u8, 2'u8]).problem == closed
    check stop(d).problem == closed
    check partialCalls == 0 and resultCalls == 0

  test "fake backend follows open/partial/stop ownership order":
    let modelDir = tempDirFile("")
    var order: seq[string]
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
      result: proc(rec: pointer): cstring = cstring(""),
      partial: proc(rec: pointer): cstring = cstring("{\"partial\":\"你好\"}"),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"完成\"}"),
      unload: proc() = order.add("library"))
    var d: VoskDecoder
    check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
      modelPath: modelDir, sampleRate: 16000,
      gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
    check order.len == 0
    var r: VoskResult = feed(d, @[1'u8, 2'u8])
    check r.problem == VoskProblem.none and r.kind == VoskEventKind.partial and r.fact.text == "你好"
    r = feed(d, @[1'u8, 2'u8])
    check r.kind == VoskEventKind.none and r.problem == VoskProblem.none
    r = stop(d)
    check r.problem == VoskProblem.none and r.kind == VoskEventKind.final and r.fact.text == "完成"
    check order == @["recognizer", "model", "library"]
    check feed(d, @[1'u8, 2'u8]).problem == closed
    check stop(d).problem == closed

  test "cancel discards result and releases once":
    let modelDir = tempDirFile("")
    var order: seq[string]
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
      result: proc(rec: pointer): cstring = cstring("{\"text\":\"不应发出\"}"),
      partial: proc(rec: pointer): cstring = cstring("{\"partial\":\"草稿\"}"),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"不应发出\"}"),
      unload: proc() = order.add("library"))
    var d: VoskDecoder
    check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
      modelPath: modelDir, sampleRate: 16000,
      gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
    let r = cancel(d)
    check r.problem == VoskProblem.none and r.kind == VoskEventKind.none and r.fact.text.len == 0
    check order == @["recognizer", "model", "library"]
    check cancel(d).problem == closed

  test "reopen and handle copy cannot overwrite or double free":
    let modelDir = tempDirFile("")
    var order: seq[string]
    var opens = 0
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = (inc opens; cast[pointer](1)),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
      partial: proc(rec: pointer): cstring = cstring(""),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"\"}"),
      unload: proc() = order.add("library"))
    let config = VoskConfig(libraryPath: "/fake/libvosk.so", modelPath: modelDir,
      sampleRate: 16000, gate: VoskGate(confirmed: true))
    var d: VoskDecoder
    let lease = testLease(backend)
    check openWithBackend(config, lease, d) == VoskProblem.none
    check openVoskDecoder(config, d) == busy
    check openWithBackend(config, lease, d) == busy
    var copy = d
    check openWithBackend(config, lease, copy) == busy
    check opens == 1 and order.len == 0
    check stop(d).problem == VoskProblem.none
    check order == @["recognizer", "model", "library"]
    check stop(copy).problem == closed
    check order == @["recognizer", "model", "library"]

  test "failed native open cleans model and library":
    let modelDir = tempDirFile("")
    var order: seq[string]
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = nil,
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      unload: proc() = order.add("library"))
    var d: VoskDecoder
    check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
      modelPath: modelDir, sampleRate: 16000,
      gate: VoskGate(confirmed: true)), testLease(backend), d) == recognizerFailed
    check order == @["model", "library"]
    check d == nil
    check cancel(d).problem == closed

  test "failed model open cleans library":
    let modelDir = tempDirFile("")
    var order: seq[string]
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = nil,
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      unload: proc() = order.add("library"))
    var d: VoskDecoder
    check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
      modelPath: modelDir, sampleRate: 16000,
      gate: VoskGate(confirmed: true)), testLease(backend), d) == modelLoadFailed
    check order == @["library"]
    check d == nil

  test "last ref without stop releases once":
    let modelDir = tempDirFile("")
    var order: seq[string]
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
      partial: proc(rec: pointer): cstring = cstring("{\"partial\":\"\"}"),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"\"}"),
      unload: proc() = order.add("library"))
    proc runLastRef() =
      var d: VoskDecoder
      check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
        modelPath: modelDir, sampleRate: 16000,
        gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
      check order.len == 0
    runLastRef()
    check order == @["recognizer", "model", "library"]

  test "explicit stop and cancel destructor do not free twice":
    let modelDir = tempDirFile("")
    var order: seq[string]
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
      partial: proc(rec: pointer): cstring = cstring("{\"partial\":\"\"}"),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"x\"}"),
      unload: proc() = order.add("library"))
    proc runExplicit(cancelIt: bool) =
      var d: VoskDecoder
      check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
        modelPath: modelDir, sampleRate: 16000,
        gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
      let r = if cancelIt: cancel(d) else: stop(d)
      check r.problem == VoskProblem.none
      check order == @["recognizer", "model", "library"]
    runExplicit(false)
    check order == @["recognizer", "model", "library"]
    order.setLen(0)
    runExplicit(true)
    check order == @["recognizer", "model", "library"]

  test "alias keeps stop result and destructor single":
    let modelDir = tempDirFile("")
    var order: seq[string]
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
      partial: proc(rec: pointer): cstring = cstring(""),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"x\"}"),
      unload: proc() = order.add("library"))
    proc runAlias() =
      var d: VoskDecoder
      check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
        modelPath: modelDir, sampleRate: 16000,
        gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
      var alias = d
      check stop(d).problem == VoskProblem.none
      check order == @["recognizer", "model", "library"]
      check stop(alias).problem == closed
      check order == @["recognizer", "model", "library"]
    runAlias()
    check order == @["recognizer", "model", "library"]

  test "early return without stop releases once":
    let modelDir = tempDirFile("")
    var order: seq[string]
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
      partial: proc(rec: pointer): cstring = cstring(""),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"\"}"),
      unload: proc() = order.add("library"))
    proc runEarly() =
      var d: VoskDecoder
      check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
        modelPath: modelDir, sampleRate: 16000,
        gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
      if order.len == 0: return
    runEarly()
    check order == @["recognizer", "model", "library"]

  test "8k private rate rejects 16002 before native":
    let modelDir = tempDirFile("")
    var acceptCalls = 0
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = discard,
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = discard,
      accept: proc(rec: pointer, data: pointer, length: cint): cint =
        inc acceptCalls
        0,
      partial: proc(rec: pointer): cstring = cstring("{\"partial\":\"\"}"),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"\"}"),
      unload: proc() = discard)
    var d: VoskDecoder
    check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
      modelPath: modelDir, sampleRate: 8000,
      gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
    var alias = d
    check feed(alias, newSeq[byte](16002)).problem == pcmChunk
    check acceptCalls == 0
    check feed(alias, newSeq[byte](16000)).problem == VoskProblem.none
    check acceptCalls == 1
    check cancel(alias).problem == VoskProblem.none

  test "native NULL/bare empty differ from JSON empty":
    let modelDir = tempDirFile("")
    var order: seq[string]
    proc openWith(partialValue, finalValue: cstring): VoskDecoder =
      let backend = VoskBackend(
        openModel: proc(path: cstring): pointer = cast[pointer](1),
        freeModel: proc(model: pointer) = order.add("model"),
        newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
        freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
        accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
        result: proc(rec: pointer): cstring = cstring(""),
        partial: proc(rec: pointer): cstring = partialValue,
        finalResult: proc(rec: pointer): cstring = finalValue,
        unload: proc() = order.add("library"))
      var d: VoskDecoder
      check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
        modelPath: modelDir, sampleRate: 16000,
        gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
      d
    var d = openWith(nil, cstring("{\"text\":\"x\"}"))
    check feed(d, @[1'u8, 2'u8]).problem == jsonMissing
    check order == @["recognizer", "model", "library"]
    order.setLen(0)
    d = openWith(cstring(""), cstring("{\"text\":\"x\"}"))
    check feed(d, @[1'u8, 2'u8]).problem == jsonMissing
    check order == @["recognizer", "model", "library"]
    order.setLen(0)
    d = openWith(cstring("{\"partial\":\"\"}"), cstring("{\"text\":\"x\"}"))
    check feed(d, @[1'u8, 2'u8]).problem == VoskProblem.none
    check order.len == 0
    check cancel(d).problem == VoskProblem.none
    check order == @["recognizer", "model", "library"]
    order.setLen(0)
    d = openWith(cstring("{\"partial\":\"x\"}"), nil)
    check stop(d).problem == jsonMissing
    check order == @["recognizer", "model", "library"]
    order.setLen(0)
    d = openWith(cstring("{\"partial\":\"x\"}"), cstring(""))
    check stop(d).problem == jsonMissing
    check order == @["recognizer", "model", "library"]
    order.setLen(0)
    d = openWith(cstring("{\"partial\":\"x\"}"), cstring("{\"text\":\"\"}"))
    check stop(d).problem == VoskProblem.none
    check order == @["recognizer", "model", "library"]

  test "test lease is one-shot per backend":
    let modelDir = tempDirFile("")
    var opens = 0
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = (inc opens; cast[pointer](1)),
      freeModel: proc(model: pointer) = discard,
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = discard,
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
      partial: proc(rec: pointer): cstring = cstring(""),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"\"}"),
      unload: proc() = discard)
    let config = VoskConfig(libraryPath: "/fake/libvosk.so", modelPath: modelDir,
      sampleRate: 16000, gate: VoskGate(confirmed: true))
    let lease = testLease(backend)
    var a, b: VoskDecoder
    check openWithBackend(config, lease, a) == VoskProblem.none
    check openWithBackend(config, lease, b) == busy
    check b == nil
    check opens == 1
    check cancel(a).problem == VoskProblem.none

  test "endpoint NULL result is jsonMissing":
    let modelDir = tempDirFile("")
    var order: seq[string]
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 1,
      result: proc(rec: pointer): cstring = nil,
      partial: proc(rec: pointer): cstring = cstring("{\"partial\":\"wrong\"}"),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"\"}"),
      unload: proc() = order.add("library"))
    var d: VoskDecoder
    check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
      modelPath: modelDir, sampleRate: 16000,
      gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
    check feed(d, @[1'u8, 2'u8]).problem == jsonMissing
    check order == @["recognizer", "model", "library"]
    check feed(d, @[1'u8, 2'u8]).problem == closed

  test "nonempty partial then last ref releases once":
    let modelDir = tempDirFile("")
    var order: seq[string]
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
      partial: proc(rec: pointer): cstring = cstring("{\"partial\":\"retained decoded text\"}"),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"\"}"),
      unload: proc() = order.add("library"))
    proc runScope() =
      var d: VoskDecoder
      check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
        modelPath: modelDir, sampleRate: 8000,
        gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
      check feed(d, @[0'u8, 0'u8]).kind == VoskEventKind.partial
    runScope()
    check order == @["recognizer", "model", "library"]

  test "nonempty partial then explicit stop releases once":
    let modelDir = tempDirFile("")
    var order: seq[string]
    let backend = VoskBackend(
      openModel: proc(path: cstring): pointer = cast[pointer](1),
      freeModel: proc(model: pointer) = order.add("model"),
      newRecognizer: proc(model: pointer, rate: cfloat): pointer = cast[pointer](2),
      freeRecognizer: proc(rec: pointer) = order.add("recognizer"),
      accept: proc(rec: pointer, data: pointer, length: cint): cint = 0,
      partial: proc(rec: pointer): cstring = cstring("{\"partial\":\"retained decoded text\"}"),
      finalResult: proc(rec: pointer): cstring = cstring("{\"text\":\"final\"}"),
      unload: proc() = order.add("library"))
    proc runStop() =
      var d: VoskDecoder
      check openWithBackend(VoskConfig(libraryPath: "/fake/libvosk.so",
        modelPath: modelDir, sampleRate: 8000,
        gate: VoskGate(confirmed: true)), testLease(backend), d) == VoskProblem.none
      check feed(d, @[0'u8, 0'u8]).kind == VoskEventKind.partial
      check stop(d).kind == VoskEventKind.final
    runStop()
    check order == @["recognizer", "model", "library"]
