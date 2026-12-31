## Host regression: Android list viewport delivery and geometry projection
## settle to an idle scheduler hint instead of keeping frames armed forever.
import std/[unittest]
import leaf/[core, components, component_description, widgets, managed_runtime]
import leaf/backends/android/ffi

proc command(context:pointer,tag:uint32,data:ptr uint8,length:csize_t,
             width,height:cdouble,measured:ptr cdouble):int32 {.cdecl,raises:[].}=
  if tag==1:
    let dims=cast[ptr UncheckedArray[cdouble]](measured)
    dims[0]=300;dims[1]=24
  0

proc application():Application=
  var items:seq[string]
  for i in 0..<100:items.add($i)
  let list=virtualList("list",items,proc(index:int):Node=
    text($index,key="row-" & $index),rowHeight=24,overscan=0,
    styles=style({"height":"96"}))
  componentApplication(host(list),"Android Pending List",300,96)

registerAndroidApplication(application)

suite "Android pending list hint":
  test "row delivery and geometry projection settle to idle":
    var cb=AndroidCallbacks(abiVersion:4,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
    var owner,mount:uint64
    require leaf_android_create(addr cb,addr owner)==0
    require leaf_android_attach(owner,300,96,1,addr mount)==0
    require leaf_android_phase(owner,mount,AndroidResume)==0
    check leaf_android_pending(owner,mount)==1
    var turns=0
    while leaf_android_pending(owner,mount)==1 and turns<8:
      require leaf_android_phase(owner,mount,AndroidTurn)==0
      inc turns
    check turns in 1..2
    check leaf_android_pending(owner,mount)==0
    require leaf_android_phase(owner,mount,AndroidTurn)==0
    check leaf_android_pending(owner,mount)==0
    check leaf_android_phase(owner,mount,AndroidPause)==0
    check leaf_android_pending(owner,mount)==0
    check leaf_android_phase(owner,mount,AndroidPause)==0
    check leaf_android_pending(owner,mount)==0
    require leaf_android_phase(owner,mount,AndroidDetach)==0
    check leaf_android_phase(owner,mount,AndroidPause)==AndroidRejected
    check leaf_android_pending(owner,mount)==0
    check leaf_android_close(owner)==0
