import std/[options,strutils,unittest]
import leaf/[core,styles]
import leaf/ui/gallery_documents

proc document(n:Node):Node =
  if n.kind==NodeKind.input:return n
  for child in n.children:
    let d=child.document
    if d!=nil:return d

proc snapshot(source:string):DocumentSnapshot =
  let d=textView("链接",source,markdown=true).document
  DocumentSnapshot(text:d.text,props:normalizeProps(d).standardUi.get.document.get)

suite "P8a document review regressions":
  test "public Markdown TextView treats the complete RTF source as literal":
    const minimal="{\\rtf1 **literal** [label](https://example.org/)}"
    const multiline=" \t\uFEFF\r\n{\\RTF20\\ansi 中文😀\r\n# 标题\r\n**粗体** *强调* [链接](https://example.org/)\r\n```json\r\n{}\r\n```\r\n<script>保持</script>\r\n}\r\n"
    var received=0
    let handle:DocumentLink=proc(url:string)=inc received
    for source in [minimal,multiline]:
      let n=textView("字面",source,markdown=true,onLink=handle).document
      check n.text==newlineText(source)
      check normalizeProps(n).standardUi.get.document.get.spans.len==0
      n.handler(click)(Event(kind:click,value:"https://example.org/"))
    check received==0

  test "normal Markdown still parses approved spans and header-like inline text is not a document header":
    let content="**中文** `code` [安全](https://example.org/) [坏](file:///tmp/x) {\\rtf1 ordinary}"
    let view=snapshot(content)
    check view.text=="中文 code 安全 [坏](file:///tmp/x) {\\rtf1 ordinary}"
    check view.props.spans.len==3
    check view.props.spans[0].format==DocFormat.strong
    check view.props.spans[1].format==DocFormat.code
    check view.props.spans[2].format==DocFormat.link
    expect ValueError:discard snapshot("{\\rtf1 " & "x".repeat(MaxDocumentBytes))

  test "actual display must match the complete accepted link snapshot, not just text and range":
    let a=snapshot("[甲😀](https://a.example/)")
    let b=snapshot("[甲😀](https://b.example/)")
    check a.text==b.text
    let selected=TextRange(first:0,last:3)
    check documentLinkTarget(a,some(a),a.text,selected)=="https://a.example/"
    check documentLinkTarget(b,some(a),a.text,selected)==""
    check documentLinkTarget(b,some(b),"甲😀旧",selected)==""
    check documentLinkTarget(b,none(DocumentSnapshot),b.text,selected)==""
    check documentLinkTarget(b,some(b),b.text,TextRange(first:2,last:3))==""
    check documentLinkTarget(b,some(b),b.text,selected)=="https://b.example/"
