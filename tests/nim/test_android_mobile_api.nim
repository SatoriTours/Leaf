## Compile-only API probe: the Android branch must not import desktop/GPUI.
import leaf
import leaf/components
import leaf/mobile
static:
  doAssert declared(materialize) and declared(itemKey)
  doAssert not declared(keyStorageBytesInternal)
  doAssert not declared(itemIndexInternal)
  doAssert not declared(stageRowsInternal)

let Root=defineComponent[int,int]("MobileApiProbe",
  proc(ctx:MountContext,p:int):int=p,
  proc(ctx:ComponentContext,p:int,m:int):UiDescription=host(text("移动 中文😀")))
proc factory(resources:HostResources):Application =
  discard resources.dataPath("notes.sqlite3")
  componentApplication(component(Root,0),"Mobile",400,600)
registerAndroidApplication(ResourceApplicationFactory(factory))
