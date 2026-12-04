import std/[os,strutils,unittest]
import leaf/core
import leaf/gallery_document_protocol
import leaf/backends/android/ffi
import ../../examples/component_gallery/[main,model]

var staged,accepted,bound:string
var effects:seq[string]
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,m:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let size=cast[ptr UncheckedArray[cdouble]](m)
    (size[0],size[1])=if tag==1:(74.0,32.0) else:(0.0,0.0)
  of 2,6,8:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],data,int(n))
    if tag==2:staged=b
    elif tag==6:bound=b
    else:effects.add(b)
  of 3:accepted=staged
  of 4:staged=""
  else:discard
  0

proc word(s:string,at:int,n=8):uint64 =
  for i in 0..<n:result=result or uint64(ord(s[at+i])) shl (8*i)
proc mark(key:string):string="/k:" & $key.len & ":" & key
proc target(s,key:string):uint64 =
  var at=s.find(mark(key))
  doAssert at>=0,key
  while at>0 and ord(s[at-1])>=32:dec at
  s.word(at-36)

when not declared(leaf_android_document_edit):
  proc leaf_android_document_edit(id,mount,session,eventMount,handle,sequence,revision,binding:uint64,
      data:ptr uint8,n:csize_t,phase,selectionOnly:uint32,anchor,caret:int32):int32=AndroidRejected

registerAndroidApplication(proc():Application =
  galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
    phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
    phoneP5Layouts=androidFactoryHasP5Layouts(),phoneP6Data=androidFactoryHasP6Data(),phoneP7=androidFactoryHasP7(),
    phoneP8Documents=androidFactoryHasP8Documents()))

const original=InitialDocument
const modified=original & "\n中文😀"
const discarded=original & "不接受"

proc scenario(abi:uint32) =
  var id,mount:uint64
  staged="";accepted="";bound="";effects.setLen(0)
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  require leaf_android_create(addr cb,addr id)==0
  defer:check leaf_android_close(id)==0
  require leaf_android_attach(id,360,700,1,addr mount)==0
  require leaf_android_phase(id,mount,AndroidResume)==0
  let session=accepted.word(4)
  let generation=bound.word(12)
  var sequence:uint64
  let frames=getEnv("LEAF_P8_EDITOR_FRAMES")
  let dir=frames / $abi
  if frames.len>0:createDir(dir)
  var batch:seq[string]
  proc save(name:string) =
    if frames.len>0:
      writeFile(dir / (name & ".lav"),accepted)
      writeFile(dir / (name & ".count"),$effects.len)
      for i,frame in effects:writeFile(dir / (name & "-effect-" & $i & ".lav"),frame)
    effects.setLen(0)
    batch.add(name)
  proc rev():uint64=accepted.word(20)
  proc turn(name:string) =
    checkpoint name
    require leaf_android_phase(id,mount,AndroidTurn)==0
    save(name)
  proc click(h:uint64):int32 =
    inc sequence
    leaf_android_event(id,mount,session,generation,h,sequence,rev(),1,0)
  proc checked(h:uint64,on:bool):int32 =
    inc sequence
    leaf_android_checked(id,mount,session,generation,h,sequence,rev(),1,uint32(on))
  proc plain(h:uint64,value:string):int32 =
    inc sequence
    leaf_android_input(id,mount,session,generation,h,sequence,rev(),1,uint32(ord(change)),
      cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),0,int32(value.len),int32(value.len))
  proc edit(h:uint64,value:string,phase=compositionNone,only=false,first= -1,last= -1,binding=1'u64):int32 =
    inc sequence
    let endPos=value.utf16Length
    leaf_android_document_edit(id,mount,session,generation,h,sequence,rev(),binding,
      cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),uint32(ord(phase)),uint32(only),
      int32(if first<0:endPos else:first),int32(if last<0:endPos else:last))
  proc visit(key,name:string) =
    checkpoint key
    require click(accepted.target(key))==0
    turn(name)
  save("directory")
  visit("nav-表单","category")
  var page=0
  while mark("entry-editor") notin accepted:
    require page<10
    inc page
    visit("catalog-next","catalog-" & $page)
  visit("entry-editor","sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batch.join("\n") & "\n")
  let doc=accepted.target("document")
  let fold=accepted.target("p8-fold")
  let reset=accepted.target("p8-reset")
  let reject=accepted.target("p8-reject-edit")
  let readonly=accepted.target("p8-read-only")
  let findNext=accepted.target("p8-next-match")
  let query=accepted.target("p8-query")
  let back=accepted.target("directory-back")
  check plain(doc,"未类型化")!=0
  check edit(doc,modified,only=true)!=0
  require edit(doc,original,only=true,first=0,last=1)==0
  turn("selected")
  require edit(doc,original & "\n中",compositionStart)==0
  turn("composing")
  check modified notin accepted
  require edit(doc,modified,compositionResult)==0
  turn("committing")
  require edit(doc,modified,compositionEnd)==0
  turn("accepted")
  check modified in accepted
  check edit(doc,modified,only=true,first=modified.utf16Length-1)!=0
  # Native Undo supplies the preceding accepted document and selection.
  require edit(doc,original)==0
  turn("undo")
  check original in accepted
  require checked(reject,true)==0
  turn("hold")
  require edit(doc,discarded)==0
  turn("refused")
  check discarded notin accepted
  require checked(reject,false)==0
  turn("release")
  require checked(readonly,true)==0
  turn("read-only")
  check edit(doc,discarded)!=0 and edit(doc,original,only=true,first=0,last=1)!=0
  require checked(readonly,false)==0
  turn("writable")
  # Use a real application search callback; the returned offsets are logical UTF-16.
  require plain(query,"radius")==0
  turn("query")
  require edit(doc,original,only=true,first=0,last=0)==0
  turn("home")
  require click(findNext)==0
  turn("found")
  check "定位到可见匹配" in accepted
  require click(fold)==0
  turn("folded")
  check "展开结构" in accepted
  check original in accepted
  require edit(doc,original,only=true,first=0,last=0)==0
  turn("fold-home")
  require click(findNext)==0
  turn("hidden-search")
  check "无可见匹配" in accepted
  require click(fold)==0
  turn("expanded")
  require click(fold)==0
  turn("folded-again")
  require edit(doc," " & original,first=1,last=1)==0
  turn("folded-edit")
  check " " & original in accepted
  require click(reset)==0
  turn("reset")
  check edit(doc,modified)!=0
  require click(back)==0
  turn("left")
  check edit(doc,original)!=0

suite "formal Android P8 Editor":
  for abi in [15'u32,16'u32]:
    test "Editor true composition, accepted selection, rejection, fold and reset (ABI " & $abi & ")":scenario(abi)
