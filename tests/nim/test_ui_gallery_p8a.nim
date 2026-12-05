import std/[options,sequtils,strutils,unittest]
import leaf
import leaf/[backend,host_protocol,styles]
import leaf/backends/win32/capabilities
import leaf/ui/gallery_documents
import ../../examples/component_gallery/[main,model,catalog]

proc find(n:Node,key:string):Node =
  if n.key==key:return n
  for child in n.children:
    let result=child.find(key)
    if result!=nil:return result

proc view(n:Node):NormalizedProps = normalizeHostProps(n,nativeStrict).normalized
proc range(first,last:int):TextRange = TextRange(first:first,last:last)

proc demo(id:string):Runtime =
  var m=initialModel().selectDemo(id)
  for item in componentCatalog:
    if item.id==id:m.category=item.category
  newRuntime(galleryApplication(m))

proc verify(n:MountedNode,theme:NativeTheme) =
  let p=n.node.view
  discard checkTypedCapabilities(n.id,n.node.kind,p,win32Capabilities(theme),strict)
  for child in n.children:child.verify(theme)

proc fire(rt:Runtime,key:string,e=Event(kind:click)) = discard rt.dispatch(key,e)

suite "P8a public and production documents":
  test "TextView defaults to literal text and only declared safe links reach business code":
    const text="# 标题\n[项目](https://example.org/docs) [坏](file:///tmp/s)\n{\\rtf1 我只是文字}"
    var addresses:seq[string]
    let linked:DocumentLink=proc(value:string)=addresses.add(value)
    let plain=textView("阅读",text,onLink=linked).find("document")
    check plain.text==text and plain.view.standardUi.get.readOnly
    check plain.view.standardUi.get.document.get.spans.len==0
    plain.handler(click)(Event(kind:click,value:"https://example.org/docs"))
    let rich=textView("阅读",text,markdown=true,onLink=linked).find("document")
    for address in ["file:///tmp/s","https://evil.invalid","https://example.org/docs"]:
      rich.handler(click)(Event(kind:click,value:address))
    check addresses== @["https://example.org/docs"]
    check rich.text.contains("{\\rtf1 我只是文字}")
    var cap=win32Capabilities(galleryLight)
    cap.controls.excl(cfGalleryDocuments)
    expect UiError:discard checkTypedCapabilities("document",rich.kind,rich.view,cap,compatible)

  test "Editor public selection and text proposals are typed and suppressed in readonly, disabled and composing":
    var accepted="中😀\n末行"
    var requests:seq[EditorChange]
    let edit:EditorRequest=proc(e:EditorChange)=requests.add(e)
    proc window(readOnly=false,disabled=false):Node =
      editor("草稿",accepted,edit,selection=some(range(1,3)),readOnly=readOnly,disabled=disabled).find("document")
    let source=window()
    check source.view.standardUi.get.document.get.selection==some(range(1,3))
    let selected=Event(kind:change,value:accepted,documentSelection:some(range(3,3)),documentSelectionOnly:true)
    source.handler(change)(selected)
    source.handler(change)(Event(kind:change,value:accepted,documentSelection:some(range(2,3))))
    source.handler(change)(Event(kind:change,value:"不会提交",composition:compositionUpdate,documentSelection:some(range(0,0))))
    window(readOnly=true).handler(change)(selected)
    window(disabled=true).handler(change)(selected)
    check requests.len==1 and requests[0].selectionOnly and requests[0].selection==range(3,3)
    check window(readOnly=true).view.standardUi.get.readOnly
    check window(disabled=true).disabled
    check editor("只读预览",accepted,nil).find("document").view.standardUi.get.readOnly
    expect ValueError:discard editor("错误选区",accepted,edit,selection=some(range(2,3)))

  test "Production Gallery keeps EDIT key stable and renders safe links, folds/search and real diffs":
    for id in ["text-view","editor","diff"]:
      let r=demo(id)
      try:
        r.find("gallery-root").verify(galleryLight)
        let initial=r.find("document").id
        r.fire("window-theme")
        check r.find("document").id==initial
        r.find("gallery-root").verify(galleryDark)
        case id
        of "text-view":
          r.fire("document",Event(kind:click,value:"https://example.org/docs"))
          check r.find("p8-link-result").node.text.contains("https://example.org/docs")
          r.fire("p8-markdown",Event(kind:change,checked:false))
          check r.find("document").node.text.startsWith("# 组件")
        of "editor":
          let before=r.find("document").node.text
          r.fire("p8-fold")
          check r.find("document").node.text==before
          check r.find("document").node.view.standardUi.get.document.get.spans.anyIt(it.format==DocFormat.hidden)
          r.fire("p8-next-match")
          check r.find("p8-search-result").node.text.contains("无可见")
          r.fire("p8-fold")
          r.fire("p8-next-match")
          check r.find("document").node.view.standardUi.get.document.get.selection.isSome
          r.fire("p8-reject-edit",Event(kind:change,checked:true))
          r.fire("document",Event(kind:change,value:"拒绝",documentSelection:some(range(2,2))))
          check r.find("document").node.text==before
          r.fire("p8-reject-edit",Event(kind:change,checked:false))
          r.fire("document",Event(kind:change,value:"新草稿",documentSelection:some(range(3,3))))
          check r.find("document").node.text=="新草稿"
          r.fire("p8-reset")
          check r.find("document").node.text==InitialDocument
          check r.find("document").node.view.control.resetToken==some(1'u64)
        of "diff":
          check r.find("document").node.text.contains("新增")
          check r.find("document").node.text.contains("删除")
          r.fire("p8-diff-same",Event(kind:change,checked:true))
          check r.find("document").node.text.contains("上下文")
          check r.find("document").node.view.standardUi.get.document.get.spans.len==0
        else:discard
      finally:r.closeRuntime()
