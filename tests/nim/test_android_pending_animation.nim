## Host regression for the animation bit in leaf_android_pending through the
## real ABI11 Android backend and managed finite tween completion.
import std/[os, unittest]
import leaf
import leaf/components
import leaf/backends/android/ffi

component PendingTween:
  animation:
    x = tween(0.0, 10.0, duration = 300.ms, autoplay = true)
  view:
    text x:
      key: "x"

proc command(context:pointer,tag:uint32,data:ptr uint8,length:csize_t,
             width,height:cdouble,measured:ptr cdouble):int32 {.cdecl,raises:[].}=
  if tag==1:
    let dims=cast[ptr UncheckedArray[cdouble]](measured)
    dims[0]=60;dims[1]=24
  0

proc application():Application=
  componentApplication(component(PendingTween,()),"Pending Tween",360,640)

registerAndroidApplication(application)

suite "Android pending animation hint":
  test "animation keeps requesting turns only while resumed and stops at completion":
    var cb=AndroidCallbacks(abiVersion:11,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
    var owner,mount:uint64
    require leaf_android_create(addr cb,addr owner)==0
    require leaf_android_attach(owner,360,640,1,addr mount)==0
    check leaf_android_pending(owner,mount)==0
    require leaf_android_phase(owner,mount,AndroidResume)==0
    check leaf_android_pending(owner,mount)==1
    require leaf_android_phase(owner,mount,AndroidTurn)==0
    check leaf_android_pending(owner,mount)==1
    require leaf_android_phase(owner,mount,AndroidPause)==0
    check leaf_android_pending(owner,mount)==0
    # Same-mount pause is idempotent and does not re-emit boundary work.
    require leaf_android_phase(owner,mount,AndroidPause)==0
    check leaf_android_pending(owner,mount)==0
    check leaf_android_phase(owner,mount,AndroidTurn)==AndroidRejected
    check leaf_android_pending(owner,mount)==0
    require leaf_android_phase(owner,mount,AndroidResume)==0
    check leaf_android_pending(owner,mount)==1
    require leaf_android_phase(owner,mount,AndroidTurn)==0
    check leaf_android_pending(owner,mount)==1
    sleep(400)
    require leaf_android_phase(owner,mount,AndroidTurn)==0
    check leaf_android_pending(owner,mount)==0
    require leaf_android_phase(owner,mount,AndroidTurn)==0
    check leaf_android_pending(owner,mount)==0
    require leaf_android_phase(owner,mount,AndroidDetach)==0
    check leaf_android_pending(owner,mount)==0
    check leaf_android_phase(owner,mount,AndroidPause)==AndroidRejected
    var nextMount:uint64
    require leaf_android_attach(owner,360,640,1,addr nextMount)==0 and nextMount>mount
    require leaf_android_phase(owner,nextMount,AndroidResume)==0
    check leaf_android_phase(owner,mount,AndroidPause)==AndroidRejected
    check leaf_android_pending(owner,mount)==0
    require leaf_android_phase(owner,nextMount,AndroidPause)==0
    require leaf_android_phase(owner,nextMount,AndroidPause)==0
    check leaf_android_phase(owner,nextMount,AndroidTurn)==AndroidRejected
    require leaf_android_phase(owner,nextMount,AndroidDetach)==0
    check leaf_android_phase(owner,nextMount,AndroidPause)==AndroidRejected
    check leaf_android_close(owner)==0
    check leaf_android_pending(owner,mount)==0
