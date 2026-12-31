## Host regression for leaf_android_pending: queued events, retained task
## completion and pause/resume/stale-mount idle reporting through the real ABI.
import std/[atomics, os, unittest]
import leaf/[core, components, component_description, component_state, widgets,
  managed_runtime, native_ffi, component_tasks]
import leaf/backends/android/ffi
export native_ffi

var staged=""
var callbacksCount=0
var factories=0
var scope:TaskScope
var result:State[string]
var value:Atomic[int]
var first=false

proc work(input:string, ctx:WorkerContext):string {.nimcall, gcsafe.}=
  input

proc application():Application=
  inc factories
  if not first:
    first=true
    value.store(0)
  let Page=defineComponent[int,State[string]]("AndroidPendingPage",
    proc(ctx:MountContext,p:int):State[string]=
      result=ctx.state("idle")
      scope=ctx.taskScope(keepWhileRetained),
    proc(ctx:ComponentContext,p:int,state:State[string]):UiDescription=
      host(column(@[
        text(ctx.value(state),key="result"),
        button("run",key="run",onClick=proc(e:Event)=
          when compileOption("threads"):
            discard startTask(scope,"work","输入",work,
              (proc(payload:string)=
                inc callbacksCount; value.store(1); discard state.set(payload)),
              (proc(err:TaskFailure)=value.store(-1)),maxResultBytes=64)
          else:
            inc callbacksCount; value.store(1); discard state.set("done"))],
        key="root",styles=style({"padding":"16","gap":"12","width":"full"}))))
  componentApplication(component(Page,0),"Android Pending",360,640)

var session,mount,revision,buttonHandle:uint64
proc command(context:pointer,tag:uint32,data:ptr uint8,length:csize_t,
             width,height:cdouble,measured:ptr cdouble):int32 {.cdecl,raises:[].}=
  if tag==1:
    let dims=cast[ptr UncheckedArray[cdouble]](measured)
    dims[0]=120;dims[1]=40
  elif tag==2:
    var bytes=newString(int(length))
    copyMem(addr bytes[0],data,int(length))
    staged=bytes
    proc u32(at:int):uint32=
      for i in 0..3:result=result or uint32(ord(bytes[at+i])) shl (i*8)
    proc u64(at:int):uint64=
      for i in 0..7:result=result or uint64(ord(bytes[at+i])) shl (i*8)
    session=u64(4);mount=u64(12);revision=u64(20)
    buttonHandle=0
    var at=36
    for i in 0..<u32(28).int:
      let kind=u32(at+24)
      let handle=u64(at+4)
      at+=36
      for j in 0..1:
        let n=u32(at).int;at+=4
        at+=n
      if kind==3:buttonHandle=handle
  0

proc tick()=sleep(1)

registerAndroidApplication(application)

suite "Android pending scheduler hint":
  test "reports queued event, pending task, pause and stale mounts only while resumable":
    var cb=AndroidCallbacks(abiVersion:1,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
    var owner,nextMount:uint64
    require leaf_android_create(addr cb,addr owner)==0
    require leaf_android_attach(owner,360,640,1,addr nextMount)==0
    check leaf_android_pending(owner,nextMount)==0 # paused/not resumed yet
    require leaf_android_phase(owner,nextMount,AndroidResume)==0
    check leaf_android_pending(owner,nextMount)==0 # idle app after startup
    require leaf_android_phase(owner,nextMount,AndroidTurn)==0
    check buttonHandle!=0 and revision!=0 and session!=0
    check leaf_android_event(owner,nextMount,session,mount,buttonHandle,1,revision,1,0)==0
    check leaf_android_pending(owner,nextMount)==1 # queued click needs a turn
    require leaf_android_phase(owner,nextMount,AndroidTurn)==0
    when compileOption("threads"):
      check leaf_android_pending(owner,nextMount)==1 # retained task reservation
      check leaf_android_phase(owner,nextMount,AndroidPause)==0
      check leaf_android_pending(owner,nextMount)==0 # paused host never requests frames
      check leaf_android_phase(owner,nextMount,AndroidPause)==0 # same-mount idempotent
      check leaf_android_phase(owner,nextMount,AndroidResume)==0
      check leaf_android_pending(owner,nextMount)==1
      var turns=0
      while leaf_android_pending(owner,nextMount)==1 and turns<200:
        require leaf_android_phase(owner,nextMount,AndroidTurn)==0
        tick()
        inc turns
      check turns<200
      check leaf_android_pending(owner,nextMount)==0
    else:
      check leaf_android_pending(owner,nextMount)==0
      require leaf_android_phase(owner,nextMount,AndroidPause)==0
      check leaf_android_pending(owner,nextMount)==0
      require leaf_android_phase(owner,nextMount,AndroidPause)==0 # same-mount idempotent
      require leaf_android_phase(owner,nextMount,AndroidResume)==0
      check leaf_android_pending(owner,nextMount)==0
    check callbacksCount==1 and value.load()==1
    require leaf_android_phase(owner,nextMount,AndroidDetach)==0
    check leaf_android_pending(owner,nextMount)==0
    check leaf_android_phase(owner,nextMount,AndroidPause)==AndroidRejected
    check leaf_android_pending(999999,nextMount)==0
    check leaf_android_close(owner)==0
    check leaf_android_pending(owner,nextMount)==0
