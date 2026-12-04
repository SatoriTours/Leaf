## Exercise the formal phone Gallery through the retained Android FFI owner.
import std/[os, json, unittest, strutils]
import leaf/[core, backend,styles,ui_contract]
import leaf/backends/android/[wire,backend]
import std/options
import leaf/backends/android/ffi
import ../../examples/component_gallery/[main, model, catalog]

var demo="button"
var staged,effects,replay:string
var rejectApply=false
var trace:seq[string]
var tracing=false
proc save(name,bytes:string) =
  let frames=getEnv("LEAF_GALLERY_FRAMES")
  if frames.len>0:writeFile(frames / (name & ".lav"),bytes)
proc word(s:string,at:int):uint64 =
  for i in 0..7:result=result or uint64(ord(s[at+i])) shl (i*8)
proc keyedHandle(frame,key:string):uint64 =
  let keyPos=frame.find("/k:" & $key.len & ":" & key)
  doAssert keyPos>=0,key
  let start=frame.rfind("root/t:",last=keyPos)
  frame.word(start-36)
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  if tag==1:
    let dimensions=cast[ptr UncheckedArray[cdouble]](measured)
    dimensions[0]=64;dimensions[1]=24
  elif tag in [2'u32,5,8]:
    var bytes=newString(int(n))
    copyMem(addr bytes[0],data,int(n))
    case tag
    of 2:
      staged=bytes
      if tracing:trace.add(bytes)
    of 5:replay=bytes
    else:effects=bytes
  elif tag==3 and rejectApply:
    rejectApply=false
    return 1
  elif tag==11:
    let dims=cast[ptr UncheckedArray[cdouble]](measured)
    dims[0]=3;dims[1]=3
  0

proc app():Application = galleryApplication(initialModel().selectDemo(demo),mobile=true,phoneP2=androidFactoryHasP2())
registerAndroidApplication(app)

suite "Formal Android Gallery":
  test "portable bundled catalog matches the canonical manifest":
    const manifest=staticRead("../../docs/ui/component-gallery/manifest.json")
    for i,row in parseJson(manifest).getElems:
      let item=componentCatalog[i]
      check [item.id,item.name,item.zh,item.category]==
        [row["id"].getStr,row["name"].getStr,row["zh"].getStr,row["category"].getStr]
    check componentCatalog.len==parseJson(manifest).len
  test "stock ABI rejects required Gallery roles; negotiated host stages every P1 page":
    for version in [8,9,10]:
      for id in p1Ids:
        demo=id
        var cb=AndroidCallbacks(abiVersion:uint32(version),structSize:uint32(sizeof(AndroidCallbacks)),command:command)
        var owner,m:uint64
        require leaf_android_create(addr cb,addr owner)==0
        defer:check leaf_android_close(owner)==0
        let attached=leaf_android_attach(owner,360,640,1,addr m)
        checkpoint "abi=" & $version & ", page=" & demo & ", attach=" & $attached
        if version==8:
          check attached!=0
        else:
          require attached==0
          save(demo & "-" & $version,staged)

  test "private wire rejects non-P1 roles, unnegotiated semantics and invalid image sidecars":
    var op=UpdateOp(kind:opCreate,nodeKind:NodeKind.input,handle:NodeHandle(1))
    op.props.standardUi=some(StandardUiProps(role:UiRole.textarea))
    expect UiError:discard encodeAndroidFrame(AndroidFrame(withGallery:true,ops: @[op]))
    op.props.standardUi=some(StandardUiProps(role:UiRole.input))
    expect UiError:discard encodeAndroidFrame(AndroidFrame(withFontWeight:true,ops: @[op]))
    op.props.standardUi=some(StandardUiProps(role:UiRole.input,imageSource:some(GalleryImageSource(bytes:"bad"))))
    expect UiError:discard encodeAndroidFrame(AndroidFrame(withGallery:true,ops: @[op]))
    op.props.standardUi=some(StandardUiProps(role:UiRole.galleryAvatar))
    expect UiError:discard encodeAndroidFrame(AndroidFrame(withGallery:true,ops: @[op]))

  test "the formal launch screen reaches all ten pages without a second owner":
    demo="button"
    var cb=AndroidCallbacks(abiVersion:10,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
    var owner,m,sequence:uint64
    require leaf_android_create(addr cb,addr owner)==0
    defer:check leaf_android_close(owner)==0
    require leaf_android_attach(owner,360,640,1,addr m)==0
    require leaf_android_phase(owner,m,AndroidResume)==0
    let first=staged
    let session=first.word(4);let mount=first.word(12)
    save("walk-launch",first)
    proc visit(key,id:string) =
      inc sequence
      doAssert leaf_android_event(owner,m,session,mount,first.keyedHandle(key),sequence,staged.word(20),1,0)==0
      doAssert leaf_android_phase(owner,m,AndroidTurn)==0
      doAssert "/k:" & $id.len & ":" & id in staged
    visit("previous","theme");save("walk-start-theme",staged)
    visit("previous","root");save("walk-root",staged)
    for id in p1Ids[1..^1]:
      visit("next",id);save("walk-" & id,staged)
      if id=="input":
        let val="保留草稿😀"
        inc sequence
        require leaf_android_input(owner,m,session,mount,staged.keyedHandle("draft"),sequence,staged.word(20),1,
          uint32(ord(EventKind.change)),cast[ptr uint8](unsafeAddr val[0]),csize_t(val.len),0,6,6)==0
        require leaf_android_phase(owner,m,AndroidTurn)==0
        save("walk-type",staged)
      if id in ["label","form"]:check "保留草稿😀" in staged

  test "real accepted turns: actions, navigation, checks, submit/reset and theme with focused draft":
    for page in ["button","checkbox","switch","form"]:
      demo=page
      var cb=AndroidCallbacks(abiVersion:10,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      var owner,m,seq:uint64
      require leaf_android_create(addr cb,addr owner)==0
      defer:check leaf_android_close(owner)==0
      require leaf_android_attach(owner,360,640,1,addr m)==0
      let initial=staged
      let session=staged.word(4);let mount=staged.word(12)
      save(page & "-initial",initial)
      require leaf_android_phase(owner,m,AndroidResume)==0
      proc click(key:string):int32 =
        inc seq
        leaf_android_event(owner,m,session,mount,initial.keyedHandle(key),seq,staged.word(20),1,0)
      proc change(key:string,v:uint32,tri=false):int32 =
        inc seq
        if tri:leaf_android_check_state(owner,m,session,mount,initial.keyedHandle(key),seq,staged.word(20),1,v)
        else:leaf_android_checked(owner,m,session,mount,initial.keyedHandle(key),seq,staged.word(20),1,v)
      proc edit(value:string,kind:EventKind,binding=1'u64):int32 =
        inc seq
        leaf_android_input(owner,m,session,mount,initial.keyedHandle("draft"),seq,staged.word(20),binding,
          uint32(ord(kind)),(if value.len==0:nil else:cast[ptr uint8](unsafeAddr value[0])),csize_t(value.len),0,3,3)
      template turn() = require leaf_android_phase(owner,m,AndroidTurn)==0
      case page
      of "button":
        check click("disabled")!=0
        require click("primary")==0;turn()
        check "本地动作次数：1" in staged
        require click("next")==0;turn()
        check "例如：北岸设计" in staged
      of "checkbox":
        require change("tristate",0)!=0 # Boolean ABI cannot target a tri-state handle
        require change("accept-check",0,true)!=0
        effects=""
        require change("tristate",0,true)==0;turn()
        require effects.len>0
        save("tri-reject",effects)
        require change("accept-check",1)==0;turn()
        require change("tristate",0,true)==0;turn()
        check "当前 off" in staged
        save("tri-accepted",staged)
        require change("tristate",1,true)==0;turn()
        check "当前 on" in staged
      of "switch":
        check change("disabled-switch",1)!=0
        require change("notifications",1)==0;turn()
        check "通知设置：开启" in staged
      of "form":
        require click("submit")==0;turn()
        check "名称不能为空" in staged
        save("form-error",staged)
        require edit("设计稿",EventKind.change)==0;turn();save("form-edit",staged)
        require click("window-theme")==0;turn();save("form-dark",staged)
        require edit("设计稿",submit)==0;turn()
        check "已保存到内存" in staged
        save("form-save",staged)
        require edit("更改😀",EventKind.change)==0;turn();save("form-modified",staged)
        require click("cancel")==0;turn()
        check "设计稿" in effects
        save("form-cancel",staged);save("form-reset-effect",effects)
        check edit("过期",EventKind.change)!=0
        require edit("设计稿",EventKind.change,2)==0;turn()
        # Native apply failure must replay the previous accepted screen on a new mount.
        replay="";rejectApply=true
        require click("window-theme")==0
        discard leaf_android_phase(owner,m,AndroidTurn)
        check "设计稿" in replay
        save("form-replay",replay)
        check click("window-theme")!=0
      else:discard

  test "phone directory visits all four categories without auto-opening a demo":
    for version in [11,12]:
      demo="button"
      var cb=AndroidCallbacks(abiVersion:uint32(version),structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      var owner,m,sequence:uint64
      require leaf_android_create(addr cb,addr owner)==0
      defer:check leaf_android_close(owner)==0
      require leaf_android_attach(owner,360,640,1,addr m)==0
      require leaf_android_phase(owner,m,AndroidResume)==0
      let session=staged.word(4);let mount=staged.word(12)
      var active=staged
      var steps:seq[string]
      var ordinal=0
      proc record(key:string) =
        for frame in trace:
          save("route-" & $version & "-" & $ordinal,frame)
          inc ordinal
        steps.add(key & " " & $ordinal)
      trace= @[staged]
      record("launch")
      proc tap(key:string) =
        trace.setLen(0)
        tracing=true
        inc sequence
        doAssert leaf_android_event(owner,m,session,mount,active.keyedHandle(key),sequence,staged.word(20),1,0)==0
        doAssert leaf_android_phase(owner,m,AndroidTurn)==0
        tracing=false
        doAssert trace.len>0,key
        active=trace[0]
        record(key)
      require "nav-基础" in active
      for category in ["表单","布局","基础","高级"]:
        tap("nav-" & category)
        let entries=itemsIn(category)
        for i,entry in entries:
          if i>0 and i mod 5==0:tap("catalog-next")
          let key="entry-" & entry.id
          check "/k:" & $key.len & ":" & key in active
          if entry.id=="accordion":
            check "未接通" in active

          if entry.id in p1Ids or entry.id in p2Ids:
            tap(key)
            check "/k:" & $entry.id.len & ":" & entry.id in active
            tap("directory-back")
            check "/k:" & $key.len & ":" & key in active
        tap("directory-back")
      let dir=getEnv("LEAF_GALLERY_FRAMES")
      if dir.len>0:writeFile(dir / ("route-" & $version & ".txt"),steps.join("\n"))

  test "catalog samples own controlled input, animations and system Back history":
    demo="button"
    for id in ["textarea","radio","toggle","attachment","progress","skeleton","spinner"]:
      checkpoint id
      let cbVersion=12'u32
      var cb=AndroidCallbacks(abiVersion:cbVersion,structSize:sizeof(AndroidCallbacks).uint32,command:command)
      var owner,m,sequence:uint64
      require leaf_android_create(addr cb,addr owner)==0
      defer:check leaf_android_close(owner)==0
      require leaf_android_attach(owner,360,640,1,addr m)==0
      require leaf_android_phase(owner,m,AndroidResume)==0
      var page=staged
      var session=page.word(4);var mount=page.word(12)
      proc turn()=doAssert leaf_android_phase(owner,m,AndroidTurn)==0
      proc tap(key:string) =
        inc sequence
        doAssert leaf_android_event(owner,m,session,mount,page.keyedHandle(key),sequence,staged.word(20),1,0)==0
        turn()
      proc checkValue(key:string,value:uint32):int32 =
        inc sequence
        leaf_android_checked(owner,m,session,mount,page.keyedHandle(key),sequence,staged.word(20),1,value)
      for item in componentCatalog:
        if item.id==id:
          tap("nav-" & item.category);page=staged
          while "/k:" & $("entry-" & id).len & ":entry-" & id notin page:
            tap("catalog-next");page=staged
          tap("entry-" & id)
          break
      # Full native attach after recreation; no synthetic route or view factory.
      require leaf_android_phase(owner,m,AndroidDetach)==0
      m=0;sequence=0
      require leaf_android_attach(owner,360,640,1,addr m)==0
      page=staged;session=page.word(4);mount=page.word(12)
      require leaf_android_phase(owner,m,AndroidResume)==0
      case id
      of "radio","toggle":
        let target=if id=="radio":"radio-compact" else:"p2-toggle"
        check checkValue((if id=="radio":"radio-locked" else:"p2-toggle-disabled"),1)==AndroidRejected
        if id=="radio":check checkValue(target,0)==AndroidRejected
        require checkValue("p2-accept",0)==0;turn()
        effects=""
        require checkValue(target,1)==0;turn()
        require effects.len>0
        require checkValue("p2-accept",1)==0;turn()
        require checkValue(target,1)==0;turn()
        if id=="radio":check "已接受：紧凑" in staged
      of "attachment":
        require checkValue("p2-protect",1)==0;turn()
        tap("attachment-action");check "附件已移除" notin staged
        require checkValue("p2-protect",0)==0;turn()
        tap("attachment-action");check "附件已移除" in staged
        tap("attachment-action");check "本地 BMP" in staged
      of "textarea":
        let value="多行😀\n草稿"
        inc sequence
        require leaf_android_input(owner,m,session,mount,page.keyedHandle("p2-editor"),sequence,staged.word(20),
          1,uint32(ord(change)),cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),0,2,4)==0
        turn();check value in staged
      else:
        if id=="progress":
          tap("p2-progress-step");check "84%" in staged
          tap("p2-progress-mode")
        sleep(24);let before=staged.word(20);turn()
        check staged.word(20)>before
        tap(if id=="progress":"p2-progress-mode" else:"animation-toggle")
        let retired=staged.word(20);sleep(24);turn()
        check staged.word(20)==retired
      # The navigation op follows its theme parent. Read the actual accepted
      # binding/history rather than manufacturing an address for a test.
      let keyPos=page.find("/k:10:navigation")
      let start=page.rfind("root/t:",last=keyPos)
      var at=start-4
      for i in 0..<4:at+=4+int(page.word(at).uint32)
      at+=28 # checked/progress, no list/row, back + navigation flags
      inc sequence
      var back=AndroidBackFact(session:session,mount:mount,handle:page.word(start-36),binding:page.word(at+36),
        sequence:sequence,revision:staged.word(20),request:1,router:page.word(at),history:page.word(at+8),
        current:page.word(at+16),previous:page.word(at+24),depth:page.word(at+32).uint32)
      require back.depth==3
      require leaf_android_back(owner,m,addr back)==0
      inc sequence;back.sequence=sequence;back.phase=2
      require leaf_android_back(owner,m,addr back)==0
      turn()
      check ":entry-" & id in staged
      if id=="radio":check checkValue("radio-compact",1)==AndroidRejected
