## Stock common controls; payload and requests are separate from HWND lifetime.
import std/[sets,tables]
import ../../[core,gallery_data_protocol]
import ./[api,measure,gallery_tabs]

const
  lvBase=0x1000'u32
  lvSetItemState* = lvBase+43
  tvBase=0x1100'u32
  lvFocused=1'u32
  lvSelected=2'u32
  lvImage=0xf000'u32
  tvExpanded=0x20'u32

type
  Lvc {.importc:"LVCOLUMNW",header:CommonControlsHeader,bycopy.}=object
    mask:UINT
    fmt,cx:int32
    pszText:WidePtr
    cchTextMax,iSubItem:int32
  Lvi {.importc:"LVITEMW",header:CommonControlsHeader,bycopy.}=object
    mask:UINT
    iItem,iSubItem:int32
    state,stateMask:UINT
    pszText:WidePtr
    cchTextMax,iImage:int32
    lParam:LPARAM
  Lvn {.importc:"NMLISTVIEW",header:CommonControlsHeader,bycopy.}=object
    hdr:TabNotice
    iItem,iSubItem:int32
    uNewState,uOldState,uChanged:UINT
  Hdi {.importc:"HDITEMW",header:CommonControlsHeader,bycopy.}=object
    mask:UINT
    fmt:int32
  Tvi {.importc:"TVITEMW",header:CommonControlsHeader,bycopy.}=object
    mask:UINT
    hItem:pointer
    state,stateMask:UINT
    pszText:WidePtr
    cchTextMax,iImage,iSelectedImage,cChildren:int32
    lParam:LPARAM
  Tvis {.importc:"TVINSERTSTRUCTW",header:CommonControlsHeader,bycopy.}=object
    hParent,hInsertAfter:pointer
    item:Tvi
  Tvn {.importc:"NMTREEVIEWW",header:CommonControlsHeader,bycopy.}=object
    hdr:TabNotice
    action:UINT
    itemOld,itemNew:Tvi
  DataView* = ref object
    data*:GalleryData
    treeHandles:seq[pointer]
    treeIndices:Table[pointer,int]
    visible:seq[int]
    fallback:int
  DataNotice* = tuple[consumed,veto:bool,action:DataGesture,id:string]

template msg(window:HWND,id:UINT,w:untyped=0,l:untyped=0):LRESULT =
  SendMessageW(window,id,cast[WPARAM](w),cast[LPARAM](l))

proc cppError(name:string) = fail("Gallery native " & name & " failed")

proc sysColor(role:int32):DWORD {.stdcall,dynlib:"user32.dll",importc:"GetSysColor",raises:[].}

proc applyDataColors*(window:HWND,v:DataView,background,foreground:uint32,system:bool) =
  if v==nil:return
  let bg=if system:sysColor(5) else:background # COLOR_WINDOW
  let fg=if system:sysColor(8) else:foreground # COLOR_WINDOWTEXT
  if v.data.kind==GalleryDataKind.tree:
    discard msg(window,tvBase+29,0,bg)
    discard msg(window,tvBase+30,0,fg)
  else:
    discard msg(window,lvBase+1,0,bg)
    discard msg(window,lvBase+38,0,bg)
    discard msg(window,lvBase+36,0,fg)
  discard InvalidateRect(window,nil,1)

proc sizeColumns*(window:HWND,v:DataView,scale:float64) =
  if v==nil or v.data.kind==GalleryDataKind.tree or v.data.columns.len==0:return
  var rc:RECT
  if GetClientRect(window,addr rc)==0:return
  let count=v.data.columns.len
  let width=max(int32(88*scale),rc.right div int32(count))
  for i in 0..<count:
    discard msg(window,lvBase+30,i,width)

proc indexOf(v:DataView,id:string):int =
  for i,r in v.data.rows:
    if r.id==id:return i
  -1

proc itemState(window:HWND,i:int,mask,state:UINT) =
  var it=Lvi(stateMask:mask,state:state)
  if msg(window,lvSetItemState,i,addr it)==0:cppError("LVM_SETITEMSTATE")

proc restoreListSelection*(window:HWND,v:DataView) =
  if v.data.kind!=GalleryDataKind.list or not v.data.selectRows:return
  let selected=int(msg(window,lvBase+12,-1,lvSelected)) # LVNI_SELECTED
  let accepted=if v.data.selected.len==0: -1 else:v.indexOf(v.data.selected[0])
  if selected!=accepted:
    if accepted>=0:window.itemState(accepted,lvSelected,lvSelected)
    else:window.itemState(selected,lvSelected,0)

proc listSetFocus(window:HWND,i:int,reveal=true) =
  if i<0:return
  window.itemState(i,lvFocused,lvFocused)
  if reveal:discard msg(window,lvBase+19,i,0)

proc applyList(window:HWND,v:DataView,data:GalleryData,first:bool) =
  let focused=int(msg(window,lvBase+12,-1,1)) # LVNI_FOCUSED
  let previous=if focused in 0..<v.data.rows.len:v.data.rows[focused].id else:""
  if first:
    let ext=if data.kind==GalleryDataKind.report:0x10025 else:0x10020
    # DOUBLEBUFFER | FULLROWSELECT | (REPORT: GRIDLINES | CHECKBOXES).
    discard msg(window,lvBase+54,ext,ext)
  if first or v.data.columns!=data.columns:
    for i in 0..<v.data.columns.len:
      if msg(window,lvBase+28,0)==0:cppError("LVM_DELETECOLUMN")
    for i,c in data.columns:
      let label=checkedWide(c.label)
      var col=Lvc(mask:7,cx:100,fmt:0,pszText:unsafeAddr label[0])
      if msg(window,lvBase+97,i,addr col)<0:cppError("LVM_INSERTCOLUMNW")
  let rebuild=first or data.rows!=v.data.rows or data.columns!=v.data.columns
  if rebuild:
    if msg(window,lvBase+9)==0:cppError("LVM_DELETEALLITEMS")
    for i,row in data.rows:
      for j,cell in row.cells:
        let label=checkedWide((if cell=="":"—" else:cell) & (if j==0 and row.disabled:" （不可用）" else:""))
        var it=Lvi(mask:1,iItem:int32(i),iSubItem:int32(j),pszText:unsafeAddr label[0])
        if j==0:
          if msg(window,lvBase+77,0,addr it)<0:cppError("LVM_INSERTITEMW")
        elif msg(window,lvBase+116,i,addr it)==0:cppError("LVM_SETITEMTEXTW")
  let checked=toHashSet(data.selected)
  for i,r in data.rows:
    if data.kind==GalleryDataKind.report:
      window.itemState(i,lvImage,(if r.disabled:0'u32 elif r.id in checked:0x2000'u32 else:0x1000'u32))
    elif data.selectRows:
      window.itemState(i,lvSelected,(if r.id in checked:lvSelected else:0'u32))
  if data.kind==GalleryDataKind.report:
    let header=cast[HWND](msg(window,lvBase+31))
    for i,c in data.columns:
      var item=Hdi(mask:4)
      if msg(header,0x120b,i,addr item)==0:cppError("HDM_GETITEMW")
      item.fmt=item.fmt and not 0x600
      if c.id==data.sort.column:item.fmt=item.fmt or (if data.sort.descending:0x200 else:0x400)
      if msg(header,0x120c,i,addr item)==0:cppError("HDM_SETITEMW")
  v.data=data
  var next=v.indexOf(previous)
  if next<0 or data.rows[next].disabled:
    if data.kind==GalleryDataKind.list and data.selected.len>0:next=v.indexOf(data.selected[0])
    else:
      next= -1
      for i,r in data.rows:
        if not r.disabled:next=i;break
  if rebuild or focused!=next:
    # A report has a native header but no viewport yet on first install.
    # ENSUREVISIBLE at zero height can leave the initial drawing origin offscreen.
    var client:RECT
    let reveal=not (first and data.kind==GalleryDataKind.report) or
      (GetClientRect(window,addr client)!=0 and client.bottom>client.top)
    window.listSetFocus(next,reveal)

proc treeCaret(window:HWND,v:DataView):int =
  v.treeIndices.getOrDefault(cast[pointer](msg(window,tvBase+10,9)), -1)

proc applyTree(window:HWND,v:DataView,data:GalleryData,first:bool) =
  var recreate=first or v.data.tree.len!=data.tree.len
  if not recreate:
    for i,r in data.tree:
      var old=v.data.tree[i]
      old.expanded=r.expanded
      if old!=r:recreate=true;break
  let previous=window.treeCaret(v)
  var previousPath:seq[string]
  if previous>=0:
    previousPath.add(v.data.tree[previous].id)
    var parent=v.data.tree[previous].parent
    while parent!="" and previousPath.len<MaxTreeLevel:
      previousPath.add(parent)
      var next=""
      for entry in v.data.tree:
        if entry.id==parent:next=entry.parent;break
      parent=next
  var children:Table[string,seq[int]]
  for i,r in data.tree:children.mgetOrPut(r.parent,@[]).add(i)
  if recreate:
    if not first and msg(window,tvBase+1,0,-0x10000)==0:cppError("TVM_DELETEITEM")
    v.treeHandles=newSeq[pointer](data.tree.len)
    v.treeIndices.clear()
  v.visible.setLen(0)
  var target:pointer
  var firstEnabled= -1
  var visibleIds:Table[string,int]
  let accepted=if data.selected.len>0:data.selected[0] else:""
  proc visit(parent:string,handle:pointer,shown:bool,depth:int) =
    if depth>=MaxTreeLevel:return
    for i in children.getOrDefault(parent):
      let r=data.tree[i]
      if recreate:
        let suffix=case r.load
          of TreeLoad.unloaded:" （可加载）"
          of TreeLoad.loading:" （加载中）"
          of TreeLoad.failed:" （加载失败；可重试）"
          of TreeLoad.loaded:(if children.hasKey(r.id):"" else:" （空文件夹）")
          of TreeLoad.leaf:""
        let label=checkedWide(r.label & suffix & (if r.disabled:" （不可用）" else:""))
        var item=Tvis(hParent:handle,hInsertAfter:cast[pointer](-0xfffe),
          item:Tvi(mask:0x41,pszText:unsafeAddr label[0],
            cChildren:ord(children.hasKey(r.id) or r.load in {TreeLoad.unloaded,TreeLoad.loading,TreeLoad.failed}).int32))
        let native=cast[pointer](msg(window,tvBase+50,0,addr item))
        if native==nil:cppError("TVM_INSERTITEMW")
        v.treeHandles[i]=native
        v.treeIndices[native]=i
      let native=v.treeHandles[i]
      if shown:
        v.visible.add(i)
        if r.id==accepted:target=native
        if not r.disabled:
          if firstEnabled<0:firstEnabled=i
          visibleIds[r.id]=i
      visit(r.id,native,shown and r.expanded,depth+1)
      if children.hasKey(r.id):
        discard msg(window,tvBase+2,(if r.expanded:2 else:1),native)
  visit("",cast[pointer](-0x10000),true,0)
  discard msg(window,tvBase+11,9,target)
  v.fallback=firstEnabled
  for id in previousPath:
    if id in visibleIds:
      v.fallback=visibleIds[id]
      break
  if target==nil and v.fallback>=0:
    # Restore the keyboard anchor without selecting on behalf of the model or
    # revealing a hidden acceptance by expanding any ancestor.
    discard msg(window,tvBase+20,0,v.treeHandles[v.fallback])
  v.data=data

proc applyData*(window:HWND,v:var DataView,data:GalleryData,scale:float64) =
  let first=v==nil
  if not first and data==v.data:return
  if first:v=DataView()
  case data.kind
  of GalleryDataKind.tree:applyTree(window,v,data,first)
  else:applyList(window,v,data,first)
  sizeColumns(window,v,scale)

proc listSelectionWrite*(v:DataView,wp:WPARAM,lp:LPARAM):DataNotice =
  if v.data.kind!=GalleryDataKind.list or not v.data.selectRows or lp==0:return
  let it=cast[ptr Lvi](lp)
  if it.stateMask!=lvSelected or (it.state and lvSelected)==0:return
  # LVS_SINGLESEL may ignore the old row's veto before notifying the new row.
  # Route the addressed request without entering that native mutation at all.
  result=(true,true,DataGesture.select,"")
  let index=cast[int](wp)
  if index in 0..<v.data.rows.len and not v.data.rows[index].disabled:
    let id=v.data.rows[index].id
    if id in v.data.selected:result.veto=false
    else:result.id=id

func code(i:int32):UINT=cast[UINT](i)

proc receiveData*(window:HWND,v:DataView,lp:LPARAM):DataNotice =
  if v==nil:return
  let header=cast[ptr TabNotice](lp)
  if v.data.kind==GalleryDataKind.tree:
    if header.code notin [code(-450),code(-454)]:return # SELCHANGINGW / ITEMEXPANDINGW
    let ev=cast[ptr Tvn](lp)
    let i=v.treeIndices.getOrDefault(ev.itemNew.hItem,-1)
    result=(true,true,DataGesture.select,"")
    if i<0 or i notin v.visible or v.data.tree[i].disabled:return
    let r=v.data.tree[i]
    if header.code==code(-454):
      result.action=if (ev.action and 2)!=0:DataGesture.expand else:DataGesture.collapse
    result.id=r.id
    return
  if header.code notin [code(-100),code(-108),code(-114)]:return
  let ev=cast[ptr Lvn](lp)
  if header.code==code(-108): # COLUMNCLICK
    let i=int(ev.iSubItem)
    if v.data.kind==GalleryDataKind.report and i in 0..<v.data.columns.len and v.data.columns[i].sortable:
      return (true,false,DataGesture.sort,v.data.columns[i].id)
    return
  let i=int(ev.iItem)
  if i notin 0..<v.data.rows.len:return
  let row=v.data.rows[i]
  if header.code==code(-114): # ITEMACTIVATE
    if not row.disabled:return (true,false,DataGesture.activate,row.id)
    return
  if (ev.uChanged and 8)==0:return
  let delta=ev.uOldState xor ev.uNewState
  if row.disabled and (ev.uNewState and (lvFocused or lvSelected))!=0:
    return (true,true,DataGesture.select,"")
  if v.data.kind==GalleryDataKind.report and (delta and lvImage)!=0:
    return (true,true,DataGesture.check,if row.disabled:"" else:row.id)
  if (delta and lvSelected)!=0:
    if v.data.kind==GalleryDataKind.list and v.data.selectRows and not row.disabled and (ev.uNewState and lvSelected)!=0:
      return (true,true,DataGesture.select,row.id)
    return (true,true,DataGesture.select,"")

proc moveData*(window:HWND,v:DataView,key:WPARAM):DataNotice =
  if v==nil or key notin [13'u,32'u,35'u,36'u,37'u,38'u,39'u,40'u]:return
  if v.data.kind==GalleryDataKind.tree:
    result.consumed=true
    let caret=window.treeCaret(v)
    let pos=if caret>=0:caret else:v.fallback
    let where=v.visible.find(pos)
    if pos>=0 and key in [13'u,32'u,37'u,39'u]:
      let r=v.data.tree[pos]
      if caret<0 and key in [13'u,32'u]:return (true,false,DataGesture.select,r.id)
      if key==37:
        if r.expanded:return (true,false,DataGesture.collapse,r.id)
        for i in v.visible:
          if v.data.tree[i].id==r.parent and not v.data.tree[i].disabled:
            return (true,false,DataGesture.select,r.parent)
      else:
        if canExpand(v.data.tree,r):
          return (true,false,DataGesture.expand,r.id)
        if key==39 and where>=0:
          for n in where+1..<v.visible.len:
            let c=v.data.tree[v.visible[n]]
            if c.parent==r.id and not c.disabled:return (true,false,DataGesture.select,c.id)
      return
    let dir=if key in [35'u,38'u]: -1 else:1
    var n=if key==35 or (where<0 and dir<0):v.visible.high
      elif key==36 or where<0:0 else:where+dir
    while n in 0..<v.visible.len:
      let r=v.data.tree[v.visible[n]]
      if not r.disabled:return (true,false,DataGesture.select,r.id)
      n+=dir
  else:
    result.consumed=true
    let pos=int(msg(window,lvBase+12,-1,1))
    if key in [13'u,32'u]:
      if pos in 0..<v.data.rows.len and not v.data.rows[pos].disabled:
        return (true,false,(if key==32 and v.data.kind==GalleryDataKind.report:DataGesture.check
          elif key==32 and v.data.selectRows:DataGesture.select else:DataGesture.activate),v.data.rows[pos].id)
      return
    let dir=if key in [35'u,37'u,38'u]: -1 else:1
    var n=if key==35 or (pos<0 and dir<0):v.data.rows.high
      elif key==36 or pos<0:0 else:pos+dir
    while n in 0..<v.data.rows.len:
      let r=v.data.rows[n]
      if not r.disabled:
        window.listSetFocus(n)
        if v.data.kind==GalleryDataKind.list and v.data.selectRows:
          return (true,false,DataGesture.select,r.id)
        return
      n+=dir
