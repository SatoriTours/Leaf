import std/[options,sequtils,strutils,unittest]
import leaf/gallery_document_protocol

suite "P8a typed documents":
  test "Markdown renders supported markup, safe links; retains literal HTML and invalid links":
    let view=markdownView("# 标题\r\n- **加粗**和`code`\n[安全](https://example.org/a) [拒绝](JaVaScRiPt:alert)\n<script>纯文字</script>")
    check view.text.startsWith("标题\n")
    check view.text.contains("加粗和code")
    check view.text.contains("[拒绝](JaVaScRiPt:alert)")
    check view.text.contains("<script>纯文字</script>")
    check view.spans.anyIt(it.format==DocFormat.link and it.target=="https://example.org/a")
    check safeDocumentLink("HTTPS://example.org/a")
    for bad in ["file:///tmp/s","data:text/plain,a","%6Aavascript:run","https:%2f%2fexample.org","https://a%0d.example"]:
      check not safeDocumentLink(bad)

  test "JSON fold ignores braces in strings and preserves the source coordinate range":
    let view=analyzeJson("{\n \"text\": \"}[\\\"\\\\\",\n \"array\": [\n  12, true\n ]\n}")
    check view.folds.len==2
    check view.spans.anyIt(it.format==DocFormat.number)
    check view.spans.anyIt(it.format==DocFormat.literal)

  test "Diff line identity includes terminal newline; canonicalizes CRLF":
    let delta=diffLines("甲\r\n旧\r\n末行", "甲\n新\n末行\n")
    check delta.len==5
    check delta.anyIt(it.kind==DiffKind.context and it.oldLine==1 and it.newLine==1)
    check delta.anyIt(it.kind==DiffKind.removed and it.text=="末行" and not it.terminated)
    check delta.anyIt(it.kind==DiffKind.added and it.text=="末行" and it.terminated)

  test "UTF-16 boundaries reject surrogate halves and search is literal, directional and visible":
    let text="一😀\nRun RUN run.*\n尾"
    check not validSelection(text,TextRange(first:2,last:3))
    check validSelection(text,TextRange(first:1,last:3))
    check literalSearch(text,"RUN",0)==some(TextRange(first:8,last:11))
    check literalSearch(text,"run",0,matchCase=false)==some(TextRange(first:4,last:7))
    check literalSearch(text,".*",utf16Length(text),backward=true)==some(TextRange(first:15,last:17))
    check literalSearch(text,"RUN",0,hidden=[TextSpan(first:7,last:11,format:DocFormat.hidden)]).isNone
    expect ValueError:discard literalSearch(text,"点",2)
    let json="{\n \"n\": 42,\n \"more\": {\n \"word\": \"hidden\"\n }\n}"
    let regions=analyzeJson(json).folds
    require regions.len==2
    let hidden=hiddenSpans(regions,@[regions[0].key,regions[1].key])
    check hidden.len==1 and literalSearch(json,"hidden",0,hidden=hidden).isNone
    check literalSearch(json,"hidden",0).isSome
    expect ValueError:discard hiddenSpans(regions,[999])

  test "diff does not fabricate output when edited middle exceeds work budget":
    check diffLines("","").len==0
    check diffLines("同样\r\n","同样\n")[0].kind==DiffKind.context
    let old="甲\n".repeat(1250)
    let after="乙\n".repeat(1250)
    expect ValueError:discard diffLines(old,after)
    check diffLines(old,old).len==1250
    expect ValueError:discard documentText("x".repeat(MaxDocumentBytes+1))
    expect ValueError:discard analyzeJson("[".repeat(MaxJsonDepth+1))
