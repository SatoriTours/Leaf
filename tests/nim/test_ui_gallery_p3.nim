import std/[options,strutils,unittest]
import leaf/[core,backend,styles,host_protocol,native_theme]
import leaf/backends/win32/capabilities
import leaf/ui/[structured_input,temporal_input,format_input]
import ../../examples/component_gallery/[main,model,catalog]

proc openDemo(id:string):Runtime =
  var m=initialModel().selectDemo(id)
  for entry in componentCatalog:
    if entry.id==id:m.category=entry.category
  newRuntime(galleryApplication(m))

proc fire(rt:Runtime,id:string,kind:EventKind,value="",key=none(StructuredKey),checked=false,
    phase=compositionNone) =
  discard rt.dispatch(id,Event(kind:kind,value:value,structuredKey:key,checked:checked,composition:phase))

proc capTree(n:MountedNode,mode:NativeTheme) =
  let node=n.node
  let normalized=normalizeHostProps(node,nativeStrict)
  discard checkTypedCapabilities(n.id,node.kind,normalized.normalized,win32Capabilities(mode),strict,
    select=normalized.select,popover=normalized.popover)
  for child in n.children:capTree(child,mode)

suite "Gallery P3 source behavior":
  test "all ten accepted samples construct a typed tree in both themes":
    check p3Ids.len==10
    for id in p3Ids:
      let rt=openDemo(id)
      try:
        capTree(rt.find("gallery-root"),galleryLight)
        rt.fire("window-theme",click)
        capTree(rt.find("gallery-root"),galleryDark)
      finally:rt.closeRuntime()

  test "number draft can remain incomplete; submit, step, disabled and rejection are independent":
    let rt=openDemo("number-input")
    defer:rt.closeRuntime()
    let editor=rt.find("value").id
    rt.fire("value",change,"-")
    rt.fire("value",submit,"-")
    check rt.find("value").node.text=="-"
    rt.fire("value",submit,"-",some(StructuredKey.up))
    check rt.find("value").node.text=="4"
    check rt.find("value").id==editor
    rt.fire("p3-accept",change,checked=false)
    rt.fire("increment",click)
    check rt.find("value").node.text=="4"
    rt.fire("p3-accept",change,checked=true)
    rt.fire("value",submit,"",some(StructuredKey.last))
    check rt.find("increment").node.disabled
    rt.fire("value",submit,"")
    check rt.find("value").node.text==""
    expect UiError:
      discard numberInput("测试","",DecimalRange(minimum:3,maximum:2,step:1),none(int))

  test "slider and whole-star rating remain controlled and reject invalid API boundaries":
    let slider=openDemo("slider")
    defer:slider.closeRuntime()
    slider.fire("p3-slider",change,"75")
    check normalizeProps(slider.find("p3-slider").node).standardUi.get.slider.get.value==75
    slider.fire("p3-accept",change,checked=false)
    slider.fire("p3-slider",change,"90")
    check normalizeProps(slider.find("p3-slider").node).standardUi.get.slider.get.value==75
    expect UiError:discard structured_input.slider("上限",0,100,5,99)
    let score=openDemo("rating")
    defer:score.closeRuntime()
    score.fire("star-5",change,checked=true)
    check normalizeProps(score.find("star-5").node).control.checked==some(true)
    check normalizeProps(score.find("star-3").node).control.checked==some(false)
    expect UiError:discard rating("星",6)

  test "select and editable select use stable keys and keep query separate":
    let select=openDemo("select")
    defer:select.closeRuntime()
    select.fire("p3-select",openChange)
    select.fire("p3-select",change,"dev")
    check select.find("p3-select").node.selectProps.get.value=="dev"
    let combo=openDemo("combobox")
    defer:combo.closeRuntime()
    combo.fire("query",change,"杭",phase=compositionUpdate)
    check combo.find("query").node.text==""
    combo.fire("query",change,"杭",phase=compositionEnd)
    let search=combo.find("search-select").node.selectProps.get
    check search.open and search.editable
    check search.options.len==1 and search.options[0].key=="hz"
    combo.fire("search-select",change,"hz")
    check combo.find("query").node.text=="杭州"
    combo.fire("query",change,"无匹配")
    check combo.find("search-select").node.selectProps.get.options[0].disabled
    combo.fire("clear-choice",click)
    check combo.find("query").node.text==""

  test "date, calendar range, time and clear use the same controlled requests":
    let calendar=openDemo("calendar")
    defer:calendar.closeRuntime()
    check calendar.find("day-23").node.disabled
    check "✓" notin calendar.find("day-23").node.text
    calendar.fire("day-22",click,key=some(StructuredKey.pageDown))
    check calendar.find("day-22").node.placeholder=="2026-12-22"
    calendar.fire("day-22",click)
    check "✓" in calendar.find("day-22").node.text
    calendar.fire("clear-date",click)
    check "✓" notin calendar.find("day-22").node.text
    let date=openDemo("date-picker")
    defer:date.closeRuntime()
    date.fire("date-edit",change,"1900-02-29")
    check normalizeProps(date.find("date-edit").node).standardUi.get.invalid
    date.fire("date-edit",submit,"2000-02-29")
    check date.find("date-edit").node.text=="2000-02-29"
    check date.find("day-29").node.placeholder=="2000-02-29"
    let clock=openDemo("time-field")
    defer:clock.closeRuntime()
    clock.fire("time-edit",submit,"23:58",some(StructuredKey.up))
    check clock.find("time-edit").node.text=="23:59"
    clock.fire("time-edit",submit,"")
    check clock.find("time-edit").node.text==""

  test "OTP and color reject illegal input, keep leading zero and revert only on cancel":
    let otp=openDemo("otp-input")
    defer:otp.closeRuntime()
    let edit=otp.find("otp-edit").id
    otp.fire("otp-edit",change,"001234")
    check otp.find("otp-edit").node.text=="001234"
    otp.fire("otp-edit",change,"001234a")
    check otp.find("otp-edit").node.text=="001234"
    otp.fire("otp-edit",change,"00123",phase=compositionStart)
    check otp.find("otp-edit").node.text=="001234"
    otp.fire("otp-edit",change,"00123")
    check otp.find("otp-edit").id==edit and otp.find("otp-edit").node.text=="00123"
    otp.fire("p3-accept",change,checked=false)
    otp.fire("otp-edit",change,"001237")
    check otp.find("otp-edit").node.text=="00123"
    let color=openDemo("color-picker")
    defer:color.closeRuntime()
    color.fire("channel-3",change,"128")
    check color.find("hex-edit").node.text=="#245DE780"
    color.fire("cancel-color",click)
    check color.find("hex-edit").node.text=="#245DE7FF"
    color.fire("hex-edit",change,"#FF00FF55")
    color.fire("apply-color",click)
    color.fire("channel-1",change,"5")
    check color.find("hex-edit").node.text=="#FF05FF55"
    color.fire("cancel-color",click)
    check color.find("hex-edit").node.text=="#FF00FF55"
