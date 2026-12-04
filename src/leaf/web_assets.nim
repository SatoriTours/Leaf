## Inert package data: one base64(name) TAB base64(bytes) LF per file.
## Neither paths nor file contents are emitted as markup or executable code.
import std/[base64, strutils, tables]
import ./[app_resources,core]

const
  MaxWebAssets* = 1024
  MaxWebAssetBytes* = 8 * 1024 * 1024 # names + payload, original bytes
  MaxWebEncodedBytes* = (MaxWebAssetBytes div 3 + 1) * 4 + MaxWebAssets * 10
type WebAssetBudget* = object
  count, bytes: int

proc charge*(b: var WebAssetBudget, name: string, size: int) =
  discard resourceRelativePath(name)
  if size notin 0..MaxStringBytes: fail("web asset exceeds individual byte budget")
  if b.count >= MaxWebAssets or name.len + size > MaxWebAssetBytes - b.bytes:
    fail("web asset package exceeds count or total byte budget")
  inc b.count
  b.bytes += name.len + size

when not defined(js):
  proc appendWebAsset*(data: var string, budget: var WebAssetBudget, name, bytes: string) =
    budget.charge(name,bytes.len)
    data.add(encode(name) & "\t" & encode(bytes) & "\n")

proc checkedDecode(value: string, limit: int): string =
  if value.len > ((limit + 2) div 3)*4: fail("encoded web asset exceeds byte budget")
  if value.len mod 4 != 0: fail("invalid web asset encoding")
  for c in value:
    if c notin {'a'..'z','A'..'Z','0'..'9','+','/','='}: fail("invalid web asset encoding")
  try: result = decode(value)
  except ValueError: fail("invalid web asset encoding")
  if result.len > limit or encode(result) != value: fail("invalid web asset encoding")

const leafWebIdentifier {.strdefine.} = ""
when defined(js) and leafWebIdentifier != "":
  import std/options

  proc getItem(key: cstring): cstring {.importjs: "window.localStorage.getItem(#)".}
  proc setItem(key, value: cstring) {.importjs: "window.localStorage.setItem(#, #)".}

  proc storageKey(key: string): cstring =
    # Validated reverse-DNS identifier cannot contain ':'; base64 preserves all key bytes.
    cstring("leaf:record:1:" & leafWebIdentifier & ":" & encode(key))

  proc readWebRecord(key: string): Option[string] =
    var raw: cstring
    try: raw = getItem(storageKey(key))
    except: fail("browser refused record read")
    if raw.isNil: return none(string)
    if raw.len > ((MaxRecordValueBytes + 2) div 3) * 4: fail("record exceeds byte limit")
    some(checkedDecode($raw, MaxRecordValueBytes))

  proc writeWebRecord(key, value: string) =
    # One atomic setItem: never remove an old value to make room for an update.
    try: setItem(storageKey(key), cstring(encode(value)))
    except: fail("browser refused record write (storage denied or quota exceeded)")

proc preparedWebResources*(data: string): HostResources =
  if data.len > MaxWebEncodedBytes: fail("web asset package is too large")
  var budget: WebAssetBudget
  var entries: Table[string,string]
  var pos = 0
  while pos < data.len:
    let stop = data.find('\n',pos)
    if stop < 0: fail("unterminated web asset record")
    let tab = data.find('\t',pos,stop)
    if tab < 0: fail("invalid web asset record")
    let name = checkedDecode(data[pos..<tab],MaxResourcePathBytes)
    let bytes = checkedDecode(data[tab+1..<stop],MaxStringBytes)
    budget.charge(name,bytes.len)
    if entries.hasKey(name): fail("duplicate web asset: " & name)
    entries[name] = bytes
    pos = stop+1
  let reader: AssetReader = proc(name:string,limit:int):string =
    if not entries.hasKey(name): fail("web asset not included: " & name)
    # Check in place before Nim JS copies the owned byte string.
    if entries[name].len > limit: fail("resource exceeds byte budget")
    entries[name]
  when defined(js) and leafWebIdentifier != "":
    textRecordResources(reader, readWebRecord, writeWebRecord)
  else:
    readOnlyResources(reader)
