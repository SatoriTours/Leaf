import std/[base64, options, os, strutils, tables, unittest]
import leaf/[core, backend, styles, host_protocol, native_theme]
import leaf/ui as standard
import leaf/backends/win32/capabilities
import leaf/ui/[gallery, avatar, gallery_image]
import ../../examples/component_gallery/[main, model, view]

const bmp = "BM\x3a\x00\x00\x00\x00\x00\x00\x00\x36\x00\x00\x00" &
  "\x28\x00\x00\x00\x01\x00\x00\x00\x01\x00\x00\x00\x01\x00\x18\x00" &
  "\x00\x00\x00\x00\x04\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00" &
  "\x00\x00\x00\x00\x00\x00\x00\x00\x21\x43\x65\x00"

suite "native Gallery P2 typed boundary":
  test "existing EDIT, grouped radio and live or animated roles work in both Gallery modes":
    let nodes = @[standard.textarea("记录\n下一行"), standard.radioGroup(@[
      standard.radioGroupItem("item","选项")],value="item"),
      standard.radioGroupItem("item","选项"), standard.badge("8"),
      standard.kbd("Esc"), standard.alert(@[standard.alertTitle("状态改变")]),
      standard.alertTitle("状态改变"), standard.alertDescription("详情"), standard.progress(68),
      core.ui(NodeKind.tag, attributes=style({"ui_role":"skeleton","ui_opacity":"750"})),
      core.ui(NodeKind.tag, text="加载", attributes=style({"ui_role":"spinner","ui_angle":"90"}))]
    for theme in [galleryLight,galleryDark]:
      for node in nodes:
        let props = normalizeHostProps(node,nativeStrict).normalized
        check checkTypedCapabilities("p2",node.kind,props,win32Capabilities(theme),strict).len == 0

  test "Gallery Toggle and Tag have different typed roles and the system theme claims neither":
    let toggle=core.ui(NodeKind.checkbox,text="固定",attributes=style({"ui_role":"galleryToggle","checked":"true"}))
    let tag=core.ui(NodeKind.tag,text="文档",attributes=style({"ui_role":"galleryTag"}))
    for node in [toggle,tag]:
      let props=normalizeHostProps(node,nativeStrict).normalized
      check checkTypedCapabilities("typed",node.kind,props,win32Capabilities(galleryLight),strict).len==0
      check checkTypedCapabilities("typed",node.kind,props,win32Capabilities(shadcnLight),strict).len==0
      expect UiError:
        discard checkTypedCapabilities("typed",node.kind,props,win32Capabilities(systemTheme),strict)

  test "bitmap input crosses host safely and required invalid bytes fail":
    for policy in [hostCompatible,nativeStrict]:
      let valid=core.ui(NodeKind.text,text="图片",styles=style({"width":"20","height":"20"}),
        attributes=style({"ui_role":"galleryImage","ui_bitmap":encode(bmp),"ui_image_fit":"contain"}))
      check normalizeHostProps(valid,policy).normalized.accessibility.label==some("图片")
      for raw in ["x",bmp[0..^2],bmp[0..17] & "\xff\xff\xff\x7f" & bmp[22..^1]]:
        expect UiError:
          discard normalizeHostProps(core.ui(NodeKind.text,text="图片",styles=style({"width":"20","height":"20"}),
            attributes=style({"ui_role":"galleryImage","ui_bitmap":encode(raw),"ui_image_fit":"contain"})),policy)
      for dims in [style({"width":"full","height":"20"}),style({"width":"999999","height":"20"})]:
        expect UiError:
          discard normalizeHostProps(core.ui(NodeKind.text,text="图片",styles=dims,
            attributes=style({"ui_role":"galleryImage","ui_bitmap":encode(bmp)})),policy)
      expect UiError:
        discard normalizeHostProps(core.ui(NodeKind.text,text="错误宿主",attributes=style(
          {"ui_role":"label","ui_bitmap":encode(bmp)})),policy)

  test "bitmap preserves pixel order, sizing, failure recovery and accessible image names":
    let bm=decodeBitmap(bmp).get
    check (bm.width,bm.height)==(1,1)
    check bm.pixels=="\x21\x43\x65\0"
    check decodeBitmap(previewBitmap).get.width==96
    check imagePlacement(96,64,120,120,ImageFit.contain)==(0,20,120,80)
    check imagePlacement(96,64,120,120,ImageFit.cover)==(-30,0,180,120)
    check decodeBitmap(bmp[0..29] & "\x01" & bmp[31..^1]).isNone
    check decodeBitmap(bmp[0..27] & "\x08" & bmp[29..^1]).isNone
    let valid=normalizeProps(avatarImage("林知远",previewBitmap))
    check valid.standardUi.get.imageFit==ImageFit.cover
    check valid.standardUi.get.imageSource.get.format==GalleryImageFormat.bmp
    check valid.accessibility.label==some("林知远")
    check valid.layout.width.get.value==36
    let fallback=normalizeProps(avatarImage("林知远","坏"))
    check fallback.standardUi.get.bitmap.isNone
    check fallback.accessibility.label==some("林知远")
    let image=normalizeProps(gallery_image.image("坏图片","本地图片"))
    check image.standardUi.get.bitmap.isNone
    check image.accessibility.label==some("本地图片 · 图片不可用")
    expect UiError: discard gallery_image.image(bmp,"设计图",width=Inf)

  test "recoverable attachments require both callbacks and read-only ones have no fake action":
    let handler: Callback=proc(e:Event)=discard
    expect UiError:discard gallery.attachment("图.png","8 B",true,onRemove=handler)
    expect UiError:discard gallery.attachment("图.png","8 B",false,onRestore=handler)
    check gallery.attachment("图.png","8 B",true).children.len==1
    for present in [false,true]:
      let action=gallery.attachment("图.png","8 B",present,handler,handler,key="test").children[^1]
      check action.key=="attachment-action"
      check not action.disabled
      check core.handler(action,click)!=nil

  test "normal PNG and JPEG remain valid image inputs rather than fallback labels":
    const png=staticRead("../fixtures/gallery_media/translucent.png")
    const jpeg=staticRead("../fixtures/gallery_media/landscape.jpg")
    for bytes in [png,jpeg]:
      let node=gallery_image.image(bytes,"本地图")
      for policy in [nativeStrict,hostCompatible]:
        let props=normalizeHostProps(node,policy).normalized
        check props.standardUi.get.imageSource.get.bytes==bytes
        check props.accessibility.label==some("本地图")
        var incapable=win32Capabilities(galleryLight)
        incapable.controls.excl(cfGalleryImageDecode)
        expect UiError:discard checkTypedCapabilities("img",node.kind,props,incapable,compatible)
        check checkTypedCapabilities("img",node.kind,props,win32Capabilities(galleryLight),strict).len==0
      let portrait=avatarImage("Ada Lovelace",bytes)
      check normalizeProps(portrait).accessibility.label==some("Ada Lovelace")
      check normalizeProps(portrait).standardUi.get.imageFit==ImageFit.cover
      check normalizeProps(avatarImage("",bytes)).control.buttonIcon==ButtonIcon.person
      check galleryImageSource(bytes[0..^2]).isNone
    check galleryImageSource(png[0..<16] & "\x00\x00\x40\x00" & png[20..^1]).isNone
    check withinImageSourceBudget(6000,4000)
    check not withinImageSourceBudget(9000,9000)
    check not withinImageSourceBudget(high(uint32),high(uint32))
    let over=jpeg[0..^3] & repeat('X',GalleryImageInputBytes) & jpeg[^2..^1]
    check galleryImageSource(over).isNone
    let split=jpeg[0..^3] & repeat('X',GalleryMediaChunkBytes) & jpeg[^2..^1]
    let node=gallery_image.image(split,"分段")
    check normalizeHostProps(node,nativeStrict).normalized.standardUi.get.imageSource.get.bytes==split
    var gap=node.attributes
    gap.del(mediaKey(0))
    expect UiError:
      discard normalizeProps(core.ui(NodeKind.text,text="错分段",styles=node.styles,attributes=gap))

  test "already-open local BMP is read without taking file ownership":
    let path=currentSourcePath().parentDir.parentDir.parentDir / "examples" / "component_gallery" / "preview.bmp"
    let file=open(path,fmRead)
    defer:file.close()
    check readBitmapFile(file)==previewBitmap
    file.setFilePos(0)
    check readBitmapFile(file)==previewBitmap
    file.setFilePos(0)
    check readImageFile(file)==previewBitmap

  test "attachment preserves action identity through accepted change and rejects protected removal":
    let rt=newRuntime(galleryApplication(initialModel().selectDemo("attachment")))
    defer:rt.closeRuntime()
    let first=rt.find("attachment-action")
    check first.node.text=="移除附件：preview.bmp"
    check normalizeProps(first.node).layout.height.get.value==28
    discard rt.dispatch("p2-protect",Event(kind:change,checked:true))
    discard rt.dispatch("attachment-action",Event(kind:click))
    check rt.find("attachment-action").node.text==first.node.text
    discard rt.dispatch("p2-protect",Event(kind:change,checked:false))
    discard rt.dispatch("attachment-action",Event(kind:click))
    let restored=rt.find("attachment-action")
    check restored.node.text=="恢复附件"
    check restored.id==first.id
    check not restored.node.disabled
    check not rt.find("p2-protect").node.disabled
    let parent=rt.find("p2-attachment")
    check parent.node.children[^1].key=="attachment-action"
    discard rt.dispatch("window-theme",Event(kind:click))
    check rt.find("attachment-action").id==first.id
    check not rt.find("attachment-action").node.disabled
    discard rt.dispatch("attachment-action",Event(kind:click))
    check rt.find("attachment-action").node.text==first.node.text
    check rt.find("attachment-action").id==first.id

  test "gallery Radio and Toggle reject without mutating their controlled model":
    let rt=newRuntime(galleryApplication(initialModel().selectDemo("radio")))
    defer:rt.closeRuntime()
    discard rt.dispatch("radio-compact",Event(kind:change,checked:true))
    check normalizeProps(rt.find("radio-normal").node).control.checked==some(false)
    check normalizeProps(rt.find("radio-compact").node).control.checked==some(true)
    discard rt.dispatch("p2-accept",Event(kind:change,checked:false))
    discard rt.dispatch("radio-normal",Event(kind:change,checked:true))
    check normalizeProps(rt.find("radio-compact").node).control.checked==some(true)
    check normalizeProps(rt.find("radio-locked").node).control.enabled==some(false)
    let toggleRt=newRuntime(galleryApplication(initialModel().selectDemo("toggle")))
    defer:toggleRt.closeRuntime()
    discard toggleRt.dispatch("p2-toggle",Event(kind:change,checked:true))
    check normalizeProps(toggleRt.find("p2-toggle").node).control.checked==some(true)
    discard toggleRt.dispatch("p2-accept",Event(kind:change,checked:false))
    discard toggleRt.dispatch("p2-toggle",Event(kind:change,checked:false))
    check normalizeProps(toggleRt.find("p2-toggle").node).control.checked==some(true)

  test "actual P2 pages attach animations and remove demand on hide, leave and close":
    for page in ["skeleton","spinner","progress"]:
      let rt=newRuntime(galleryApplication(initialModel().selectDemo(page)))
      if page=="progress":
        check not rt.animationPumpPending
        discard rt.dispatch("p2-progress-mode",Event(kind:click))
        let props=normalizeProps(rt.find("progress-spinner").node)
        check $props.standardUi.get.role=="galleryIndeterminateProgress"
        check props.layout.height.get.value==8
        check props.control.progress.isNone
      check rt.animationPumpPending
      check rt.pumpAnimations(0).sampledAnimations==1
      check rt.pumpAnimations(500).sampledAnimations==1
      check rt.pumpAnimations(700,visible=false).sampledAnimations==0
      if page!="progress":
        discard rt.dispatch("animation-toggle",Event(kind:click))
      else:discard rt.dispatch("p2-progress-mode",Event(kind:click))
      check not rt.animationPumpPending
      check rt.pumpAnimations(1000).sampledAnimations==0
      if page!="progress":discard rt.dispatch("animation-toggle",Event(kind:click))
      else:discard rt.dispatch("p2-progress-mode",Event(kind:click))
      check rt.animationPumpPending
      discard rt.dispatch("nav-表单",Event(kind:click))
      check not rt.animationPumpPending
      rt.closeRuntime()
      check not rt.animationPumpPending
