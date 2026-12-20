import std/[os,strutils,unittest]
import leaf/[core,managed_runtime,component_description,gallery_document_protocol]
import leaf/components
import leaf/ui/gallery_documents as doc
import leaf/ui/gallery_navigation as nav
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged,accepted,bound:string
var hosted=false
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,m:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let size=cast[ptr UncheckedArray[cdouble]](m)
    (size[0],size[1])=(74.0,32.0)
  of 2,6:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],data,int(n))
    if tag==2:staged=b else:bound=b
  of 3:accepted=staged
  of 4:staged=""
  else:discard
  0

proc word(s:string,i:int,n=8):uint64 =
  for k in 0..<n: result=result or uint64(ord(s[i+k])) shl (k*8)
proc marker(key:string):string="/k:" & $key.len & ":" & key
proc handle(s,key:string):uint64 =
  var at=s.find(marker(key))
  doAssert at>=0,key
  while at>0 and ord(s[at-1])>=32:dec at
  s.word(at-36)
proc linkRange(s,target:string):tuple[first,last:uint32] =
  let at=s.find(target)
  doAssert at>16
  doAssert s.word(at-4,4)==uint64(target.len)
  doAssert s.word(at-8,4)==uint64(ord(DocFormat.link))
  (uint32(s.word(at-16,4)),uint32(s.word(at-12,4)))

when not declared(leaf_android_document_link):
  proc leaf_android_document_link(id,mount,session,epoch,target,seq,rev,binding:uint64,
      first,last:uint32):int32=AndroidRejected
when not declared(androidFactoryHasP8Documents):
  proc androidFactoryHasP8Documents():bool=false

registerAndroidApplication(proc():Application =
  if hosted:return componentApplication(host(nav.scrollable("嵌套文档",@[
    doc.textView("阅读","[链接](https://example.org)",markdown=true)],180)),"Nested reader")
  when compiles(galleryApplication(mobile=true,phoneP8Documents=true)):
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
      phoneP5Layouts=androidFactoryHasP5Layouts(),phoneP6Data=androidFactoryHasP6Data(),phoneP7=androidFactoryHasP7(),
      phoneP8Documents=androidFactoryHasP8Documents())
  else:
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
      phoneP5Layouts=androidFactoryHasP5Layouts(),phoneP6Data=androidFactoryHasP6Data(),phoneP7=androidFactoryHasP7()))

proc scenario(abi:uint32,demo:string) =
  var id,mount:uint64
  accepted="";staged="";bound=""
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  require leaf_android_create(addr cb,addr id)==0
  defer:check leaf_android_close(id)==0
  require leaf_android_attach(id,360,700,1,addr mount)==0
  require leaf_android_phase(id,mount,AndroidResume)==0
  let session=accepted.word(4)
  let gen=bound.word(12)
  var seq:uint64
  let frames=getEnv("LEAF_P8_READER_FRAMES")
  let dir=frames / ($abi & "-" & demo)
  if frames.len>0:createDir(dir)
  var batches:seq[string]
  proc save(name:string) =
    if frames.len>0:writeFile(dir / (name & ".lav"),accepted)
    batches.add(name)
  proc rev():uint64=accepted.word(20)
  proc turn(name:string) =
    checkpoint name
    require leaf_android_phase(id,mount,AndroidTurn)==0
    save(name)
  proc click(h:uint64):int32 =
    inc seq
    leaf_android_event(id,mount,session,gen,h,seq,rev(),1,0)
  proc checked(h:uint64,value:bool):int32 =
    inc seq
    leaf_android_checked(id,mount,session,gen,h,seq,rev(),1,uint32(value))
  proc link(h:uint64,first,last:uint32,r=0'u64):int32 =
    inc seq
    let seen=if r==0:rev() else:r
    leaf_android_document_link(id,mount,session,gen,h,seq,seen,seen,first,last)
  proc visit(key,name:string) =
    checkpoint key
    require click(accepted.handle(key))==0
    turn(name)
  save("directory")
  visit(if demo=="diff":"nav-高级" else:"nav-基础","category")
  var page=0
  while marker("entry-" & demo) notin accepted:
    require page<10
    inc page
    visit("catalog-next","catalog-" & $page)
  visit("entry-" & demo,"sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batches.join("\n") & "\n")
  let back=accepted.handle("directory-back")
  let document=accepted.handle("document")
  if demo=="text-view":
    let style=accepted.handle("p8-markdown")
    let (a,b)=accepted.linkRange("https://example.org/docs")
    check "<script>这一行只是文本。</script>" in accepted
    check "**语义加粗**" notin accepted
    let originalRevision=rev()
    require leaf_android_resize_result(id,mount,216,700)==0
    check rev()==originalRevision
    save("narrow")
    require leaf_android_resize_result(id,mount,360,700)==0
    check rev()==originalRevision
    save("wide")
    check link(document,a-1,b)!=0
    check link(document,a,b+1)!=0
    let old=rev()
    require link(document,a,b)==0
    check link(document,a,b)!=0
    turn("linked")
    check "收到链接请求：https://example.org/docs" in accepted
    require checked(style,false)==0
    turn("raw")
    check "**语义加粗**" in accepted
    check "[查看项目说明](https://example.org/docs)" in accepted
    check link(document,a,b,old)!=0
    check link(document,a,b)!=0
    require checked(style,true)==0
    turn("markdown")
    check "<script>这一行只是文本。</script>" in accepted
  else:
    let unchanged=accepted.handle("p8-diff-same")
    check "上下文 |" in accepted and "新增 |" in accepted and "删除 |" in accepted
    check link(document,0,0)!=0
    require checked(unchanged,true)==0
    turn("unchanged")
    check "上下文 |" in accepted and "新增 |" notin accepted and "删除 |" notin accepted
  require click(back)==0
  turn("left")
  check link(document,0,0)!=0

suite "formal Android P8 document readers":
  for abi in [15'u32,16'u32]:
    test "TextView bounded link and Markdown versus literal source (ABI " & $abi & ")":scenario(abi,"text-view")
    test "Diff formats structured rows and unchanged state (ABI " & $abi & ")":scenario(abi,"diff")
  test "document cannot masquerade as passive P5 scroll content":
    hosted=true
    defer:hosted=false
    var id,mount:uint64
    staged="";accepted=""
    var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
    require leaf_android_create(addr cb,addr id)==0
    defer:check leaf_android_close(id)==0
    check leaf_android_attach(id,360,700,1,addr mount)!=0
    check staged.len==0 and accepted.len==0
