## System RichEdit views: caller owns document text, selection, and all actions.
import std/[json,jsonutils,math,options,tables]
import ../[core,styles,gallery_document_protocol]
import ../ui as standard
export gallery_document_protocol

type
  DocumentLink* = proc(target:string) {.closure.}
  EditorChange* = object
    text*:string
    selection*:TextRange
    selectionOnly*:bool
  EditorRequest* = proc(request:EditorChange) {.closure.}

proc surface(view:DocumentView,mode:DocumentMode,key:string,height:float64,readOnly,disabled:bool,
    selection:Option[TextRange],reset:uint64,onChange,onClick:Callback):Node =
  if key=="" or classify(height) in {fcNan,fcInf,fcNegInf} or height<80 or height>1000:
    fail("invalid document surface")
  let props=DocumentProps(mode:mode,spans:view.spans,selection:selection)
  validateDocumentProps(view.text,props)
  var attrs=style({"ui_role":"galleryDocument","multiline":"true","ui_read_only": $readOnly,
    "ui_document": $props.toJson()})
  if reset!=0:attrs["input_reset_token"]= $reset
  core.ui(NodeKind.input,key=key,text=view.text,disabled=disabled,onChange=onChange,onClick=onClick,
    styles=style({"width":"full","height": $height}),attributes=attrs)

proc textView*(label,text:string,markdown=false,onLink:DocumentLink=nil,key="text-view",height=220.0):Node =
  let view=if markdown:markdownView(text) else:DocumentView(text:documentText(text))
  proc link(e:Event) =
    if e.kind!=click or onLink==nil or not safeDocumentLink(e.value):return
    for span in view.spans:
      if span.format==DocFormat.link and span.target==e.value:
        onLink(span.target)
        return
  standard.field(@[standard.label(label),
    surface(view,DocumentMode.text,"document",height,true,false,none(TextRange),0,nil,link)],key=key)

proc editor*(label,text:string,request:EditorRequest,language=EditorLanguage.plain,
    folded:openArray[int]=[],selection=none(TextRange),resetToken=0'u64,readOnly=false,
    disabled=false,key="editor",height=240.0):Node =
  let value=documentText(text)
  var view=DocumentView(text:value)
  var warning=""
  if language==EditorLanguage.json:
    var parsed:JsonView
    try:parsed=analyzeJson(value)
    except ValueError as error:warning=error.msg
    if warning=="":
      view.spans=parsed.spans & hiddenSpans(parsed.folds,folded)
    elif folded.len!=0:fail("folds require a current bounded JSON analysis")
  elif folded.len!=0:fail("plain text does not have JSON folds")
  if view.spans.len>MaxDocumentSpans:fail("editor formatting exceeds document budget")
  let viewing=readOnly or request==nil
  proc update(e:Event) =
    if viewing or disabled or e.kind!=change or e.documentSelection.isNone or
        e.composition notin {compositionNone,compositionEnd}:return
    var current:string
    try:current=documentText(e.value)
    except ValueError:return # Controlled native settlement restores the last accepted value.
    if validSelection(current,e.documentSelection.get):
      request(EditorChange(text:current,selection:e.documentSelection.get,selectionOnly:e.documentSelectionOnly))
  let gutter=core.ui(NodeKind.text,key="line-numbers",text="逻辑行号",
    styles=style({"width":"44","height": $height}),attributes=style({"ui_role":"galleryDocumentGutter"}))
  let edit=surface(view,DocumentMode.editor,"document",height,viewing or disabled,disabled,selection,resetToken,update,nil)
  let row=core.ui(NodeKind.row,key="editor-line",children= @[gutter,edit],styles=style({"width":"full"}))
  var nodes= @[standard.label(label),row]
  if warning!="":nodes.add(standard.fieldError(warning,"document-limit"))
  standard.field(nodes,key=key)

proc diff*(label,before,after:string,key="diff",height=250.0):Node =
  let view=diffDocument(before,after)
  standard.field(@[standard.label(label),
    surface(view,DocumentMode.diff,"document",height,true,false,none(TextRange),0,nil,nil)],key=key)
