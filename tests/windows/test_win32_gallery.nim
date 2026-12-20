when not defined(windows): {.error:"Native gallery tests require Windows".}
import ../fixture_app
import std/[options, unittest, widestrs]
import leaf/[ui_thread, native_layout, native_theme, backend_session]
import leaf/components
import leaf/backend as protocol
import leaf/backends/win32/[api, host, backend, skin]
import leaf/ui as ui
import leaf/ui/[gallery, avatar, icons]

proc childNamed(parent: HWND, name: string): HWND =
  proc visit(window: HWND, payload: LPARAM): BOOL {.stdcall,raises:[].} =
    var caption: array[256,WCHAR]
    discard GetWindowTextW(window,addr caption[0],int32(caption.len))
    let query=cast[ptr tuple[name:string, found:HWND]](payload)
    if $cast[WideCString](addr caption[0])==query.name:
      query.found=window
      return 0
    1
  var query=(name:name,found:HWND(nil))
  discard EnumChildWindows(parent,visit,cast[LPARAM](addr query))
  query.found

proc clientHeight(w: HWND): float64 =
  var bounds: RECT
  require GetWindowRect(w,addr bounds)!=0
  float64(bounds.bottom-bounds.top)*96/float64(GetDpiForWindow(w))

suite "gallery native HWND":
  test "same EDIT survives mode refresh; three-state is stock and controlled":
    var dark=false
    var state=CheckState.mixed
    var accept=false
    var events: seq[CheckState]
    var disabledClicks=0
    var draft="未提交中文"
    let root = proc(ctx:ComponentContext, draftState:State[string]):Node =
      ui.theme((if dark:UiColorMode.dark else:UiColorMode.light),column(@[
        ui.field(@[ui.label("项目名称"),gallery.input(ctx.value(draftState),key="edit",
          onChange=proc(e:Event)=
            draft=e.value
            discard draftState.update(proc(_:string):string=e.value))]),
        ui.checkbox("受控半选",state,key="mixed",onChange=proc(e: Event)=
          events.add(e.checkState.get)
          if accept: state=e.checkState.get),
        gallery.button("普通按钮",key="action"),
        gallery.button("加载中", key="busy",loading=true,onClick=proc(e: Event)=inc disabledClicks),
        gallery.button("移除附件",key="compact",size=UiSize.iconSm,
          variant=UiVariant.ghost,icon=ButtonIcon.close),
        row(@[avatar.avatar("　林知远 "),avatar.avatar(""),icons.icon(ButtonIcon.person,"用户图标")])],
        styles=style({"width":"full","padding":"12","gap":"8"})), key="root")
    let testRoot=defineComponent[int,State[string]]("GalleryNativeFixture",
      proc(ctx:MountContext,p:int):State[string]=ctx.state(draft),
      proc(ctx:ComponentContext,p:int,draftState:State[string]):UiDescription=host(root(ctx,draftState)))
    let activity=newUiScopeActivity()
    let app=componentApplication(component(testRoot,0),"Native Gallery fixture",650,470).withNativeTheme(galleryLight)
    let runtime=newRuntime(guardUiApplication(app,
      proc():uint64=uint64(GetCurrentThreadId()),activity))
    let h=createHost(app.title,DipSize(width:650,height:470),theme=galleryLight)
    h.setStartupScope(proc():bool=activity.busy or runtime.installingUpdate or runtime.installingHook)
    let win=newWin32Backend(h)
    try:
      let s=win.attachWin32Backend(runtime,protocol.strict)
      win.bindSession(s)
      h.bindSession(s,proc():bool=activity.busy)
      let window=h.windowHandle
      let edit=childNamed(window,"未提交中文")
      let label=childNamed(window,"项目名称")
      let mixed=childNamed(window,"受控半选")
      let button=childNamed(window,"普通按钮")
      let busy=childNamed(window,"加载中")
      let compact=childNamed(window,"移除附件")
      let person=childNamed(window,"用户图标")
      require edit!=nil and label!=nil and mixed!=nil and button!=nil and busy!=nil and compact!=nil and person!=nil
      let namedAvatar=childNamed(window,"林知远")
      require namedAvatar!=nil
      check abs(clientHeight(namedAvatar)-36)<=1
      check childNamed(window,"默认头像")!=nil
      check abs(clientHeight(edit)-34)<=1
      check abs(clientHeight(button)-34)<=1
      check abs(clientHeight(compact)-28)<=1
      check abs(clientHeight(person)-16)<=1
      check (GetWindowLongW(mixed,GWL_STYLE) and 0xf)==6
      check SendMessageW(mixed,BM_GETCHECK,0,0)==2
      discard SendMessageW(busy,BM_CLICK,0,0)
      s.drainEvents()
      check disabledClicks==0 and IsWindowEnabled(busy)==0
      discard SendMessageW(mixed,BM_CLICK,0,0)
      s.drainEvents()
      check events== @[CheckState.off]
      check SendMessageW(mixed,BM_GETCHECK,0,0)==2
      accept=true
      for i,expected in [CheckState.off,CheckState.on,CheckState.mixed]:
        discard SendMessageW(mixed,BM_CLICK,0,0)
        s.drainEvents()
        discard runtime.refresh()
        check events.len==i+2 and events[^1]==expected
        check SendMessageW(mixed,BM_GETCHECK,0,0)==ord(expected)
      discard SendMessageW(label,0x0201,0,0)
      check GetFocus()==edit
      discard SendMessageW(edit,EM_SETSEL,0,0)
      let insert=newWideCString("新增")
      discard SendMessageW(edit,0x00c2,1,cast[LPARAM](unsafeAddr insert[0])) # EM_REPLACESEL with Undo
      require SendMessageW(edit,0x00c6,0,0)!=0 # Stock EDIT created a real undo record.
      s.drainEvents()
      discard runtime.refresh()
      check draft=="新增未提交中文"
      discard SendMessageW(edit,EM_SETSEL,1,3)
      require SendMessageW(edit,0x00c6,0,0)!=0 # EM_CANUNDO
      let created=win.diagnostics.creates
      dark=true
      discard runtime.refresh()
      check h.nativeTheme==galleryDark
      check win.diagnostics.creates==created
      check childNamed(window,"新增未提交中文")==edit
      check GetFocus()==edit
      check SendMessageW(edit,EM_GETSEL,0,0)==0x00030001
      require SendMessageW(edit,0x00c6,0,0)!=0
      discard SendMessageW(edit,0x00c7,0,0) # EM_UNDO
      s.drainEvents()
      discard runtime.refresh()
      check draft=="未提交中文"
      check childNamed(window,"未提交中文")==edit
    finally:
      h.destroyHost()
      runtime.closeRuntime()
      check win.diagnostics.liveWindows==0
      check win.diagnostics.liveFonts==0
      check win.diagnostics.liveRoots==0
