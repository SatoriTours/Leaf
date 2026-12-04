## Pure controlled-editor state machine. This module owns no native resources,
## no Runtime and no platform imports: it maps observed native edits and
## accepted model values to explicit edit effects (force cancel composition,
## set text, set checked, set selection).
##
## The state machine is deliberately additive: callers that never observe a
## composition or reset token keep the previous controlled-input behaviour.
import std/[options, unicode]
import ./core

type
  ControlValue* = object
    ## Backend-neutral control value. `isCheck` selects checkbox/toggle mode.
    text*: string
    checked*, isCheck*: bool
    checkState*: Option[CheckState]

  Selection16* = object
    ## UTF-16 code unit selection range.
    anchor*, caret*: int

  PreparedModelAccept* = object
    ## Owned editor-model delta prepared before an accept window. `accept` only
    ## moves these values into the live editor state; no dynamic ControlValue
    ## text is copied or allocated in that window.
    accepted*: ControlValue
    conflict*: Option[ControlValue]

  EditorState* = object
    accepted*, native*: ControlValue
    phase*: CompositionPhase
    latestObserved*, lastSettled*, acceptedRevision*, consumedResetToken*: uint64
    conflict*: Option[ControlValue]
    pendingReset*: Option[uint64]
    selection*: Selection16

  EditEffectKind* = enum
    forceCancelComposition, setText, setChecked, setSelection

  EditEffect* = object
    kind*: EditEffectKind
    value*: ControlValue
    selection*: Selection16
    force*: bool

proc nativeMultilineText*(text: string): string =
  ## Win32 EDIT requires CRLF, unlike portable Nim/SQLite text. Canonicalize at
  ## the native boundary so selection offsets and accepted text use one form.
  var index = 0
  while index < text.len:
    if text[index] == '\r':
      result.add("\r\n")
      if index + 1 < text.len and text[index + 1] == '\n': inc index
    elif text[index] == '\n': result.add("\r\n")
    else: result.add(text[index])
    inc index

proc toUnits(text: string): seq[uint16] =
  ## UTF-16 code units for a Nim UTF-8 string.
  for rune in text.runes:
    let code = uint32(rune.int)
    if code <= 0xFFFF'u32:
      result.add(uint16(code))
    else:
      let value = code - 0x10000'u32
      result.add(uint16(0xD800'u32 or (value shr 10)))
      result.add(uint16(0xDC00'u32 or (value and 0x3FF'u32)))

proc utf16Len(text: string): int = toUnits(text).len

proc clampPos(pos, limit: int, units: seq[uint16]): int =
  ## Clamp a UTF-16 position to the new text boundary without splitting a
  ## surrogate pair. Applied to every position, including ones inside the
  ## common prefix, so a shared high surrogate can never leave the caret in
  ## the middle of a pair.
  result = max(0, min(pos, limit))
  if result > 0 and result < units.len and
      units[result] >= 0xDC00'u16 and units[result] <= 0xDFFF'u16:
    dec result

proc clampSelection(selection: Selection16, fromText, toText: string): Selection16 =
  ## Positions inside the common prefix are preserved; the rest clamp to the
  ## new text boundary. Every position still passes the UTF-16 boundary check.
  discard fromText
  let units = toUnits(toText)
  let limit = units.len
  Selection16(anchor: clampPos(selection.anchor, limit, units),
    caret: clampPos(selection.caret, limit, units))

proc newEditorState*(accepted: ControlValue): EditorState =
  ## Fresh editor state: native mirrors the accepted value, no composition,
  ## no observed sequence, no conflict and no pending reset.
  result.accepted = accepted
  result.native = accepted
  result.phase = compositionNone
  result.latestObserved = 0
  result.lastSettled = 0
  result.acceptedRevision = 0
  result.consumedResetToken = 0
  result.conflict = none(ControlValue)
  result.pendingReset = none(uint64)
  result.selection = Selection16(anchor: 0, caret: 0)

proc observeEditor*(s: var EditorState, value: ControlValue,
                    phase: CompositionPhase, selection: Selection16,
                    sequence: uint64) =
  ## Record one observed native edit. Conflicts are never written here: only a
  ## successful `acceptModel` may update the conflict.
  when defined(leafProtocolProbes):
    echo "OBS in seq=", sequence, " valLen=", value.text.len,
      " nativeLen=", s.native.text.len, " acceptedLen=", s.accepted.text.len,
      " latest=", s.latestObserved, " settled=", s.lastSettled,
      " phase=", phase, " hwndUnaware=1"
  s.native = value
  s.phase = phase
  s.selection = selection
  if sequence > s.latestObserved: s.latestObserved = sequence
  when defined(leafProtocolProbes):
    echo "OBS out nativeLen=", s.native.text.len, " latest=", s.latestObserved

proc prepareModelAccept*(s: EditorState, value: ControlValue): PreparedModelAccept =
  ## Prepare-time ownership: copy the dynamic accepted/conflict values here so
  ## an accept window can move them without allocating.
  result.accepted = value
  # A successful accept outside composition makes the latest accepted value
  # authoritative: any older composition conflict must not override it.
  if s.phase == compositionNone:
    result.conflict = none(ControlValue)
  elif value != s.native:
    result.conflict = some(value)
  else:
    result.conflict = none(ControlValue)

proc acceptPreparedModel*(s: var EditorState, prepared: var PreparedModelAccept,
                          revision: uint64,
                          resetToken: Option[uint64] = none(uint64)) {.raises: [].} =
  ## Accept-window path: move prepared accepted/conflict values and update only
  ## scalar metadata. Never copies dynamic ControlValue text.
  s.accepted = move(prepared.accepted)
  s.acceptedRevision = revision
  s.conflict = move(prepared.conflict)
  # The outstanding reset request is monotonic too: a lower, same, zero or
  # removed token must never lower a token that was already accepted but not
  # yet executed.
  if resetToken.isSome and resetToken.get > s.consumedResetToken and
      (s.pendingReset.isNone or resetToken.get > s.pendingReset.get):
    s.pendingReset = resetToken

proc acceptModel*(s: var EditorState, value: ControlValue, revision: uint64,
                  resetToken: Option[uint64]) =
  ## Compatibility helper for callers outside the publish/accept boundary.
  ## The Win32 accept window uses prepareModelAccept/acceptPreparedModel.
  var prepared = s.prepareModelAccept(value)
  s.acceptPreparedModel(prepared, revision, resetToken)

proc acceptModel*(s: var EditorState, value: ControlValue, revision: uint64) =
  var prepared = s.prepareModelAccept(value)
  s.acceptPreparedModel(prepared, revision)

proc settleEditor*(s: var EditorState, sequence: uint64): seq[EditEffect] =
  ## Handle a normal acknowledgement. Old or future sequences produce no
  ## setter; an unfinished composition produces none either. Same text keeps
  ## the selection and composition untouched.
  when defined(leafProtocolProbes):
    echo "SETTLE in seq=", sequence, " latest=", s.latestObserved,
      " settled=", s.lastSettled, " nativeLen=", s.native.text.len,
      " acceptedLen=", s.accepted.text.len, " phase=", s.phase,
      " isCheck=", s.native.isCheck
  if sequence > s.latestObserved: return
  if sequence < s.latestObserved: return
  s.lastSettled = sequence
  if s.phase in {compositionStart, compositionUpdate, compositionResult}:
    return
  if s.phase == compositionEnd and s.conflict.isSome:
    let value = s.conflict.get
    s.conflict = none(ControlValue)
    if value.isCheck or s.native.isCheck:
      if s.native.checked != value.checked or s.native.checkState != value.checkState:
        result.add EditEffect(kind: setChecked, value: value,
          selection: s.selection, force: false)
    elif s.native.text != value.text:
      result.add EditEffect(kind: setText, value: value,
        selection: clampSelection(s.selection, s.native.text, value.text),
        force: false)
    return
  if s.native.isCheck or s.accepted.isCheck:
    if s.native.checked != s.accepted.checked or s.native.checkState != s.accepted.checkState:
      result.add EditEffect(kind: setChecked, value: s.accepted,
        selection: s.selection, force: false)
    return
  when defined(leafProtocolProbes):
    echo "SETTLE out emitSetText=", s.native.text != s.accepted.text,
      " nativeLen=", s.native.text.len, " acceptedLen=", s.accepted.text.len
  if s.native.text != s.accepted.text:
    result.add EditEffect(kind: setText, value: s.accepted,
      selection: clampSelection(s.selection, s.native.text, s.accepted.text),
      force: false)

proc rejectHiddenEdit*(s:var EditorState,observed:ControlValue,sequence:uint64):seq[EditEffect] =
  ## A hidden action cannot complete its business composition. Reconcile
  ## against the latest accepted value (not an older in-flight composition
  ## conflict), without touching a newer observation or an equal native value.
  if sequence!=s.latestObserved:return
  s.native=observed
  s.phase=compositionNone
  s.conflict=none(ControlValue)
  s.settleEditor(sequence)

proc resetEffects*(s: EditorState): seq[EditEffect] =
  ## Emit the explicit composition-cancel sequence for a pending reset token.
  ## Generation alone never consumes the token: only `completeReset` does.
  if s.pendingReset.isSome and s.pendingReset.get > s.consumedResetToken:
    let tail = utf16Len(s.accepted.text)
    let selection = Selection16(anchor: tail, caret: tail)
    result.add EditEffect(kind: forceCancelComposition, value: s.accepted,
      selection: selection, force: true)
    result.add EditEffect(kind: setText, value: s.accepted,
      selection: selection, force: true)
    result.add EditEffect(kind: setSelection, value: s.accepted,
      selection: selection, force: true)

proc completeReset*(s: var EditorState, token: uint64) =
  ## Consume the token only after every native effect has fully succeeded.
  if s.pendingReset.isSome and s.pendingReset.get == token and
      token > s.consumedResetToken:
    # A reset invalidates old binding events; none may keep the editor pending.
    s.lastSettled = s.latestObserved
    s.consumedResetToken = token
    s.pendingReset = none(uint64)
