import std/json

type CatalogItem* = object
  id*, name*, zh*, category*: string

const categories* = ["基础","表单","布局","高级"]
const p1Ids* = ["root","theme","button","input","checkbox","switch","label","form","avatar","icon"]
const p2Ids* = ["textarea","radio","toggle","badge","tag","kbd","alert","group-box",
  "description-list","progress","skeleton","spinner","image","attachment"]
const p3Ids* = ["number-input","slider","rating","select","combobox","calendar",
  "date-picker","time-field","otp-input","color-picker"]
# The only P4 action pages this private Android slice implements. The 70-item
# catalog order and every other entry stay unchanged.
const p4ActionIds* = ["menu","dropdown-button","notification","tooltip","dialog","sheet","popover","command"]
const p5DisclosureIds* = ["accordion","collapsible"]
const p5NavigationIds* = ["stepper","tabs","sidebar","settings"]
const p5LayoutIds* = ["resizable","scrollable","status-bar","toolbar"]
const p6DataIds* = ["list","pagination","data-table","tree","virtual-list"]
const p7Ids* = ["bubble","marker","message","questionnaire","message-scroller"]
const p8DocumentIds* = ["text-view","diff","editor"]
const p8VisualIds* = ["carousel","chart"]
const p8WorkspaceIds* = ["dock","grid-layout"]
const namedInputIds* = ["number-input","time-field","otp-input"]
const rangeColorIds* = ["slider","rating","color-picker"]
const calendarIds* = ["calendar","date-picker"]
const selectIds* = ["select","combobox"]
const manifest = staticRead("catalog.json")

proc loadCatalog(): seq[CatalogItem] =
  for row in parseJson(manifest):
    result.add(CatalogItem(id:row["id"].getStr,name:row["name"].getStr,
      zh:row["zh"].getStr,category:row["category"].getStr))

let componentCatalog* = loadCatalog()

proc itemsIn*(category: string): seq[CatalogItem] =
  for item in componentCatalog:
    if item.category==category: result.add(item)
