## Data-only description; no caller closures or platform state.
import std/[algorithm,sets,strutils,tables,unicode]

const
  MaxPageItems* = 1_000_000_000
  MaxPageSize* = 256
  MaxDataRows* = 4096
  MaxDataColumns* = 16
  MaxDataBytes* = 512*1024
  MaxTreeLevel* = 32

type
  PageWindow* = tuple[page,pages,first,finish:int]
  DataColumn* = object
    id*,label*:string
    numeric*:bool
    sortable*:bool
  DataRow* = object
    id*:string
    cells*:seq[string]
    disabled*:bool
  SortOrder* = object
    column*:string
    descending*:bool
  TreeLoad* {.pure.} = enum leaf, loaded, unloaded, loading, failed
  TreeEntry* = object
    id*,parent*,label*:string
    disabled*,expanded*:bool
    load*:TreeLoad
    generation*:uint64
  GalleryDataKind* {.pure.} = enum list, report, tree
  DataGesture* {.pure.} = enum select, activate, check, sort, expand, collapse
  GalleryData* = object
    kind*:GalleryDataKind
    columns*:seq[DataColumn]
    rows*:seq[DataRow]
    tree*:seq[TreeEntry]
    selected*:seq[string]
    selectRows*:bool
    sort*:SortOrder
  PageCheck* {.pure.} = enum off, on, mixed

func pageWindow*(total,size,page:int):PageWindow =
  if total notin 0..MaxPageItems or size notin 1..MaxPageSize or page<0:
    raise newException(ValueError,"invalid item count, page size or page")
  if total==0:return
  let pages=1+(total-1) div size
  let effective=min(page,pages-1)
  (effective,pages,effective*size,min(total,(effective+1)*size))

func requireString(value:string,limit:int,empty=false) =
  if (value.len==0 and not empty) or value.len>limit or '\0' in value or validateUtf8(value) != -1:
    raise newException(ValueError,"invalid gallery data label, cell or id")

func columnIndex*(columns:openArray[DataColumn],id:string):int =
  for i,c in columns:
    if c.id==id:return i
  -1

func validateRows*(columns:openArray[DataColumn],rows:openArray[DataRow],sort:SortOrder) =
  if columns.len notin 1..MaxDataColumns or rows.len>MaxDataRows:
    raise newException(ValueError,"gallery data exceeds row or column budget")
  var seen:HashSet[string]
  var bytes=0
  for c in columns:
    requireString(c.id,128)
    requireString(c.label,1024)
    if c.id in seen:raise newException(ValueError,"duplicate column id")
    seen.incl(c.id)
  if sort.column!="" and columns.columnIndex(sort.column)<0:
    raise newException(ValueError,"invalid sort column")
  seen.clear()
  for r in rows:
    requireString(r.id,128)
    bytes+=r.id.len
    if r.id in seen or r.cells.len!=columns.len:
      raise newException(ValueError,"duplicate row id or cell count mismatch")
    seen.incl(r.id)
    for i,cell in r.cells:
      requireString(cell,2048,true)
      bytes+=cell.len
      if columns[i].numeric and cell!="":
        if not (cell[0] in {'-','+'} or cell[0] in {'0'..'9'}) or
            (cell.len==1 and cell[0] in {'-','+'}):
          raise newException(ValueError,"invalid integer cell")
        for j,ch in cell:
          if ch notin {'0'..'9'} and (j!=0 or ch notin {'-','+'}):
            raise newException(ValueError,"invalid integer cell")
        discard parseBiggestInt(cell)
    if bytes>MaxDataBytes:raise newException(ValueError,"gallery data exceeds byte budget")

proc sortedPage*(columns:openArray[DataColumn],rows:openArray[DataRow],
    sort:SortOrder,size,page:int):seq[DataRow] =
  validateRows(columns,rows,sort)
  let bounds=pageWindow(rows.len,size,page)
  let order=columns.columnIndex(sort.column)
  var indices=newSeq[int](rows.len)
  for i in 0..<indices.len:indices[i]=i
  if order>=0:
    let numeric=columns[order].numeric
    let data= @rows
    indices.sort(proc(a,b:int):int =
      let x=data[a].cells[order]
      let y=data[b].cells[order]
      if x.len==0 or y.len==0:
        result=cmp(ord(x.len==0),ord(y.len==0))
      else:
        result=if numeric:cmp(parseBiggestInt(x),parseBiggestInt(y)) else:cmp(x,y)
        if sort.descending:result= -result
      if result==0:result=cmp(a,b))
  for i in bounds.first..<bounds.finish:result.add(rows[indices[i]])

func acceptedSelection*(rows:openArray[DataRow], ids:openArray[string]):seq[string] =
  let requested=toHashSet(ids)
  for r in rows:
    if not r.disabled and r.id in requested:result.add(r.id)

func currentPageCheck*(page:openArray[DataRow],selected:openArray[string]):PageCheck =
  let ids=toHashSet(selected)
  var chosen,total:int
  for r in page:
    if not r.disabled:
      inc total
      if r.id in ids:inc chosen
  if chosen==0:PageCheck.off
  elif chosen==total:PageCheck.on
  else:PageCheck.mixed

func replacePageSelection*(rows,page:openArray[DataRow],selected:openArray[string],checked:bool):seq[string] =
  var ids=toHashSet(selected)
  for r in page:
    if not r.disabled:
      if checked:ids.incl(r.id)
      else:ids.excl(r.id)
  for r in rows:
    if not r.disabled and r.id in ids:result.add(r.id)

func canExpand*(entries:openArray[TreeEntry],entry:TreeEntry):bool =
  if entry.disabled or entry.expanded:return false
  if entry.load in {TreeLoad.unloaded,TreeLoad.failed}:return true
  if entry.load!=TreeLoad.loaded:return false
  for other in entries:
    if other.parent==entry.id:return true

func validTree*(entries:openArray[TreeEntry]) =
  if entries.len>MaxDataRows:raise newException(ValueError,"tree exceeds node budget")
  var indices:Table[string,int]
  var parents:HashSet[string]
  var bytes=0
  for i,e in entries:
    requireString(e.id,128)
    requireString(e.parent,128,true)
    requireString(e.label,1024)
    if e.id in indices:raise newException(ValueError,"duplicate tree id")
    if e.expanded and e.load!=TreeLoad.loaded:
      raise newException(ValueError,"only loaded branches can be expanded")
    if e.load==TreeLoad.loading and e.generation==0:
      raise newException(ValueError,"loading tree branch needs request generation")
    indices[e.id]=i
    parents.incl(e.parent)
    bytes+=e.id.len+e.parent.len+e.label.len
    if bytes>MaxDataBytes:raise newException(ValueError,"tree exceeds byte budget")
  for e in entries:
    if e.expanded and e.id notin parents:
      raise newException(ValueError,"an empty folder cannot be expanded")
    var parent=e.parent
    var depth=0
    while parent!="":
      inc depth
      if depth>=MaxTreeLevel or parent==e.id or parent notin indices:
        raise newException(ValueError,"tree has invalid parent, cycle or depth")
      let p=entries[indices[parent]]
      if p.load!=TreeLoad.loaded:raise newException(ValueError,"parent must be loaded")
      parent=p.parent

func treeVisible*(entries:openArray[TreeEntry],entry:TreeEntry):bool =
  var parent=entry.parent
  for _ in 0..<MaxTreeLevel:
    if parent=="":return true
    var found=false
    for r in entries:
      if r.id==parent:
        if not r.expanded:return false
        parent=r.parent
        found=true
        break
    if not found:return false

func acceptsTreeResult*(entries:openArray[TreeEntry],id:string,generation:uint64):bool =
  for e in entries:
    if e.id==id:return e.load==TreeLoad.loading and generation!=0 and e.generation==generation

func validateData*(data:GalleryData) =
  if data.selected.len>MaxDataRows:raise newException(ValueError,"too many selected ids")
  case data.kind
  of GalleryDataKind.tree:
    validTree(data.tree)
    if data.columns.len!=0 or data.rows.len!=0 or data.selected.len>1 or not data.selectRows:
      raise newException(ValueError,"invalid native tree shape")
    if data.selected.len==1:
      for e in data.tree:
        if e.id==data.selected[0] and not e.disabled:return
      raise newException(ValueError,"invalid selected tree id")
  of GalleryDataKind.list, GalleryDataKind.report:
    validateRows(data.columns,data.rows,data.sort)
    if data.tree.len!=0 or data.selected!=acceptedSelection(data.rows,data.selected):
      raise newException(ValueError,"invalid selection or flat entry shape")
    if data.kind==GalleryDataKind.list and (data.columns.len>2 or data.selected.len>1 or
        (not data.selectRows and data.selected.len!=0) or data.sort.column!=""):
      raise newException(ValueError,"invalid list mode")
    if data.kind==GalleryDataKind.report and not data.selectRows:
      raise newException(ValueError,"invalid report mode")
