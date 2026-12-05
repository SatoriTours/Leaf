import std/[json, os, sets, strutils, tables]

const repo = currentSourcePath().parentDir.parentDir.parentDir
const gallery = repo / "docs/ui/component-gallery"
let manifest = parseFile(gallery / "manifest.json")
let ledgerPath = gallery / "native-coverage.json"
doAssert fileExists(ledgerPath), "missing native coverage ledger"
let ledger = parseFile(ledgerPath)
let phases = [
  "Root Theme Button Input Checkbox Switch Label Form Avatar Icon",
  "Textarea Radio Badge Tag Kbd Alert Progress Skeleton Spinner Toggle GroupBox DescriptionList Image Attachment",
  "NumberInput Slider Rating Select Combobox Calendar DatePicker TimeField OtpInput ColorPicker",
  "Dialog Popover Tooltip Menu DropdownButton Notification Sheet Command",
  "Accordion Collapsible Tabs Sidebar Toolbar StatusBar Scrollable Resizable Settings Stepper",
  "List Pagination DataTable Tree VirtualList",
  "Bubble Marker Message MessageScroller Questionnaire",
  "TextView Editor Diff Chart Carousel Dock GridLayout Speech"]
var expected = initTable[string, string]()
for i, names in phases:
  for name in names.splitWhitespace():
    doAssert not expected.hasKey(name)
    expected[name] = "P" & $(i+1)
var idPhase = initTable[string, string]()
for row in manifest:
  idPhase[row["id"].getStr] = expected[row["name"].getStr]
doAssert ledger.kind == JArray and ledger.len == 70 and idPhase.len == 70
var seen = initHashSet[string]()
for row in ledger:
  let id = row["id"].getStr
  doAssert id in idPhase and id notin seen, "unexpected or duplicate id: " & id
  seen.incl id
  doAssert row["phase"].getStr == idPhase[id], "wrong phase: " & id
  let status = row["nativeStatus"].getStr
  doAssert status in ["planned", "in-progress", "blocked", "passed-scoped"]
  for field in ["api", "example", "tests", "evidence", "limitations"]:
    doAssert row[field].kind == JArray, id & ": " & field
  for field in ["example", "tests"]:
    for path in row[field]:
      doAssert fileExists(repo / path.getStr), "missing " & path.getStr
  if status == "passed-scoped":
    doAssert row["evidence"].len > 0 and row["api"].len > 0 and row["tests"].len > 0
echo "Native gallery: 70 unique ids and planned phases verified"
