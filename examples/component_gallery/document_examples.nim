## P8a uses public, caller-owned inputs only. Nothing is opened, saved or executed.
import std/[options,tables]
import leaf/[core,styles]
import leaf/ui as ui
import leaf/ui/[gallery,gallery_documents]
import ./[model,structured_examples]

const Prose = """# 组件排版说明
长中文可以换行。默认文本保持常规字重，重点使用 **语义加粗** 和 *强调*。
- 使用 `6px` 圆角。
- 为焦点保留高对比描边。

> 这是本地阅读示例，点击链接只发送目标。
[查看项目说明](https://example.org/docs)

```json
{"radius": 6}
```
<script>这一行只是文本。</script>
"""
const Before = """:root {
  --radius: 10px;
  --title: "旧主题说明";
}
"""
const After = """:root {
  --radius: 6px;
  --title: "原生画廊使用可复制的长中文逐行对比。";
  --line: #dfe4ec;
}
"""

proc p8aExample*(id:string,m:GalleryModel,bindAction:GalleryAction,mobile=false):seq[Node] =
  proc action(label,key:string,update:proc(v:var GalleryModel,e:Event),disabled=false):Node =
    gallery.button(label,bindAction(update),key,disabled=disabled)
  proc row(items:seq[Node]):Node =
    if not mobile:
      return core.ui(NodeKind.row,children=items,styles=style({"gap":"12","width":"full"}))
    var children=items
    for i,n in items:
      var css=n.styles
      css["width"]="full"
      children[i]=core.ui(n.kind,key=n.key,text=n.text,disabled=n.disabled,attributes=n.attributes,
        styles=css,onClick=n.handler(click),onChange=n.handler(change))
    core.ui(NodeKind.row,children=children,styles=style({"gap":"8","width":"full"}))
  case id
  of "text-view":
    proc link(target:string) =
      let apply=bindAction(proc(v:var GalleryModel,e:Event)=v.documentLink=target)
      apply(Event(kind:click))
    result= @[ui.switch("解释受限 Markdown",m.markdown,key="p8-markdown",
      onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.markdown=e.checked)),
      textView("排版示例",Prose,markdown=m.markdown,onLink=link,key="p8-text-view"),
      ui.fieldDescription(if m.documentLink.len==0:"拖选并复制；链接不会自动打开。"
        else:"收到链接请求：" & m.documentLink,key="p8-link-result")]
  of "editor":
    proc edit(request:EditorChange) =
      let apply=bindAction(proc(v:var GalleryModel,e:Event)=
        if not v.documentReject:
          if v.documentBody!=request.text:
            v.documentBody=request.text
            v.documentFolds= @[]
          v.documentSelection=some(request.selection))
      apply(Event(kind:change))
    var analysis:JsonView
    try:analysis=analyzeJson(m.documentBody)
    except ValueError:discard
    let canFold=analysis.folds.len>0
    let fold=if canFold:analysis.folds[0].key else: -1
    proc seek(backward:bool):Callback =
      bindAction(proc(v:var GalleryModel,e:Event)=
        if v.documentQuery.len==0:return
        var hidden:seq[TextSpan]
        if v.documentFolds.len>0:hidden=hiddenSpans(analyzeJson(v.documentBody).folds,v.documentFolds)
        let selected=v.documentSelection
        let start=if selected.isSome:
          (if backward:selected.get.first else:selected.get.last)
          else:(if backward:utf16Length(v.documentBody) else:0)
        var match=none(TextRange)
        try:match=literalSearch(v.documentBody,v.documentQuery,start,backward,not v.ignoreSearchCase,hidden)
        except ValueError:discard
        v.documentNote=if match.isSome:"定位到可见匹配。" else:"此方向无可见匹配；不循环。"
        if match.isSome:v.documentSelection=match)
    result= @[editor("theme.json · JSON",m.documentBody,edit,EditorLanguage.json,m.documentFolds,
      m.documentSelection,m.documentReset,m.documentReadOnly,key="p8-editor"),
      row(@[action((if fold in m.documentFolds:"展开结构" else:"折叠首个结构"),"p8-fold",
        proc(v:var GalleryModel,e:Event)=
          if fold>=0:v.documentFolds=(if fold in v.documentFolds: @[] else: @[fold]),disabled=not canFold),
        action("显式重置","p8-reset",proc(v:var GalleryModel,e:Event)=
          if v.documentReset<high(uint64):
            inc v.documentReset
            v.documentBody=InitialDocument
            v.documentFolds= @[]
            v.documentSelection=some(TextRange()))]),
      row(@[ui.switch("只读",m.documentReadOnly,key="p8-read-only",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.documentReadOnly=e.checked)),
        ui.switch("拒绝编辑",m.documentReject,key="p8-reject-edit",
          onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.documentReject=e.checked))]),
      ui.field(@[ui.label("字面查找"),gallery.input(m.documentQuery,
        bindAction(proc(v:var GalleryModel,e:Event)=v.documentQuery=e.value),key="p8-query")]),
      row(@[gallery.button("向前找",seek(false),key="p8-next-match"),
        gallery.button("向后找",seek(true),key="p8-prev-match"),
        ui.checkbox("忽略 ASCII 大小写",m.ignoreSearchCase,
          bindAction(proc(v:var GalleryModel,e:Event)=v.ignoreSearchCase=e.checked),key="p8-ignore-case")]),
      ui.fieldDescription(m.documentNote,"p8-search-result")]
  of "diff":
    result= @[ui.switch("显示未改版本",m.unchangedDiff,key="p8-diff-same",
      onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.unchangedDiff=e.checked)),
      diff("主题样式 · 旧行 / 新行",Before,(if m.unchangedDiff:Before else:After),key="p8-diff")]
  else:discard
