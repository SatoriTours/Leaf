## Real Android adapter and its LAV bytes, without claiming device execution.
import std/[unittest, options, tables, os]
import ../fixture_app
import leaf/[backend, backend_session, native_layout, styles]
import leaf/backends/android/backend as android_backend
import leaf/backends/android/[wire,list_geometry,list_layout,list_protection]

type Recorder = ref object
  frame, accepted: AndroidFrame
  reject: bool

proc adapter(r: Recorder,size:DipSize,lists:bool,editors=false):AndroidAdapter =
  var p = AndroidPlatform(withLists:lists)
  p.measure = proc(e:MountedEntity,s:DipSize):DipSize = DipSize(width:s.width,height:12)
  if editors:p.editEffects=proc(w:AndroidEditorWrite) = discard
  p.stage = proc(f:AndroidFrame) =
    r.frame=f
    if r.reject: fail("refuse staged geometry")
  p.apply = proc() = r.accepted=r.frame
  p.discardStage = proc() = discard
  p.rebind = proc(id,mount:uint64) = discard
  p.restore = proc(f:AndroidFrame) = r.accepted=f
  p.restoreGeometry = p.restore
  p.dispose = proc() = discard
  newAndroidAdapter(p,size)

proc box(f:AndroidFrame,h:NodeHandle):LayoutBox =
  for b in f.boxes:
    if b.handle==h:return b
  raise newException(AssertionDefect,"missing Android layout handle")
proc save(f:AndroidFrame,name:string) =
  let dir=getEnv("LEAF_ANDROID_LAYOUT_FRAMES")
  if dir.len>0:writeFile(dir / name,encodeAndroidFrame(f))

proc leaf(id,parent,index:int,k:NodeKind,name:string,l=LayoutProps()):UpdateOp =
  UpdateOp(kind:opCreate,handle:NodeHandle(id),parent:NodeHandle(parent),index:index,
    nodeKind:k,nodeId:name,props:NormalizedProps(layout:l))
proc dim(n:float):Option[Dimension] = some(Dimension(kind:dkFixed,value:n))

suite "Android layout parity":
  test "strict accepts only the new shared layout features, not list capability on old hosts":
    for listAware in [false,true]:
      let caps=androidCapabilities(withLists=listAware)
      check (virtualList in caps.kinds)==listAware
      check caps.overflows=={overflowHidden}
      for p in [LayoutProps(minWidth:some(1.0)),LayoutProps(maxHeight:some(40.0)),
          LayoutProps(flexShrink:some(2.0)),LayoutProps(justify:some(justifyAround)),
          LayoutProps(justify:some(justifyEvenly))]:
        var reason=""
        try: discard checkTypedCapabilities("group",row,NormalizedProps(layout:p),caps,strict)
        except UiError as e: reason=e.msg
        check reason==""

  test "fixed item clip ends at slot even when root and descendant require 60; variable rows measure 60":
    for mode in ["fixed","variable","editor"]:
      let variable=mode=="variable"
      let editors=mode=="editor"
      let r=Recorder()
      let a=r.adapter(DipSize(width:100,height:80),true,editors)
      let back=a.protocol
      back.rebind(1,1)
      let meta=HostListProps(sourceGeneration:1,itemCount:10,rowHeight:(if variable:0.0 else:32.0),
        estimate:32,overscan:0,heightMode:(if variable:HostHeightMode.variable else:HostHeightMode.uniform))
      var list=leaf(2,1,0,virtualList,"list",LayoutProps(width:dim(100),height:dim(110)))
      list.list=some(meta)
      var ops= @[leaf(1,0,0,column,"outer",LayoutProps(paddingY:some(4.25))),list]
      for i in 0..2:
        var item=leaf(10+i,2,i,column,"item" & $i,LayoutProps(minHeight:some(60.0)))
        item.row=some(NativeRowBinding(listHandle:list.handle,sourceGeneration:1,itemIndex:i,itemKey: $i))
        ops.add(item)
        ops.add(leaf(20+i,10+i,0,(if editors:NodeKind.input else:NodeKind.button),"action" & $i,LayoutProps(minHeight:some(60.0),
          width:dim(100))))
      # Exercise the adapter below the capability gate independently, so the
      # old gate cannot mask a false-green frame/wire/physical-holder result.
      let batch=UpdateBatch(revision:1,ops:ops)
      back.prepare(batch);back.apply(batch)
      back.accepted(default(Table[NodeHandle,MountedEntity]),1)
      r.frame.save(mode & "-init.lav")
      check a.requestListOffset(list.handle,1,8.5)
      check a.flushListGeometry()
      let f=r.frame
      f.save(mode & "-scroll.lav")
      let step=if variable:60.0 else:32.0
      check f.ops.len==0 and f.revision==1
      check f.listProjections[0].geometry.prefix(1)==step
      check f.listProjections[0].geometry.offset==8.5
      let bytes=encodeAndroidFrame(f)
      check bytes[0..<4]=="LAV4"
      var pos=36 # zero ops in the actual geometry-only frame
      proc word():uint64 =
        for shift in countup(0,56,8):
          result=result or (uint64(ord(bytes[pos])) shl shift);inc pos
      for b in f.boxes:
        check NodeHandle(word())==b.handle
        var v:array[8,float64]
        for n in v.mitems:n=cast[float64](word())
        if b.handle.raw in 10'u64..12'u64 or b.handle.raw in 20'u64..22'u64:
          let i=int(b.handle.raw mod 10)
          let top=4.25-8.5+float(i)*step
          check b.rect.y==top and b.rect.height==60
          check v[1]==top and v[3]==60
          let lo=max(4.25,top)
          let hi=max(lo,min(75.75,top+step))
          if not variable:
            check b.clip.y==lo and b.clip.height==hi-lo
            check v[5]==lo and v[7]==hi-lo
          elif i<2:
            check min(v[5]+v[7],v[1]+v[3])-max(v[5],v[1])==hi-lo
      if editors:
        check a.recordRowProtection(NodeHandle(20),1,1,1,{rowFocused,rowComposing})
        check a.requestListOffset(list.handle,1,80)
        check a.flushListGeometry()
        check r.frame.listProjections[0].protected == @[0]
        r.frame.save("editor-parked.lav")
      back.dispose()

  test "strict retained update changes bounded shrink and fractional justify only on acceptance":
    var changed=false
    let rt=newRuntime(fixtureApplication(proc():Node =
      column(@[
        row(@[text("a",key="a",styles=style({"width":"80","flex_shrink":"2","min_width":"35",
              "height":"40","max_height":"18"})),
            text("b",key="b",styles=style({"width":"40","flex_shrink":"1",
              "height":"2","min_height":"18"})),text("c",key="c",styles=style({"width":"10"}))],
          key="shrink",styles=style({"width":"100","max_width":(if changed:"70" else:"90"),"gap":"5"})),
        row(@[text("x",key="x",styles=style({"width":"10"})),text("y",key="y",styles=style({"width":"10"}))],
          key="space",styles=style({"width":"91.25","gap":"6","justify":(if changed:"evenly" else:"around")}))])))
    let r=Recorder()
    let a=r.adapter(DipSize(width:100,height:100),false)
    let s=attachBackend(rt,a.protocol,HostContext(sessionId:9,mountGeneration:1,
      contentWidth:100,contentHeight:100,scale:1),strict)
    defer:dispose(s)
    proc handle(key:string):NodeHandle = s.handleFor(rt.find(key).id)
    let handles=[handle("a"),handle("b"),handle("c"),handle("x"),handle("y")]
    let before=r.accepted
    before.save("ordinary-init.lav")
    check before.box(handles[0]).rect==DipRect(width:40,height:18)
    check before.box(handles[1]).rect==DipRect(x:45,width:30,height:18)
    check before.box(handles[2]).rect.x==80
    check before.box(handles[3]).rect.x==16.3125
    check before.box(handles[4]).rect.x==64.9375
    changed=true
    r.reject=true
    expect UiError: discard rt.refresh()
    check rt.acceptedRevision==before.revision
    check r.accepted.boxes==before.boxes
    r.reject=false
    require rt.refresh()
    check handles==[handle("a"),handle("b"),handle("c"),handle("x"),handle("y")]
    let after=r.accepted
    after.save("ordinary-update.lav")
    check after.revision==before.revision+1 and after.ops.len==2
    for op in after.ops:check op.kind==opUpdate
    check after.box(handles[0]).rect==DipRect(width:35,height:18)
    check after.box(handles[1]).rect==DipRect(x:40,width:15,height:18)
    check after.box(handles[2]).rect.x==60
    check after.box(handles[3]).rect.x==21.75
    check after.box(handles[4]).rect.x==59.5
