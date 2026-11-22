import std/[sequtils, strutils]
import leaf/[reading, reading_wrap]
import std/[unittest, options]
import leaf/[core, widgets, styles, backend, native_theme, host_protocol, native_edit]
import leaf/backends/win32/capabilities

suite "native notebook control contracts":
  test "Win32 multiline canonicalization preserves blank lines and existing CRLF":
    check nativeMultilineText("中文\n\n😀\r\n尾行\r终") == "中文\r\n\r\n😀\r\n尾行\r\n终"
    check nativeMultilineText("a\r\nb") == "a\r\nb"

  test "multiline remains explicit and a missing platform capability is rejected":
    let props = normalizeProps(input("第一行\n第二行", multiline = true))
    check props.control.multiline == some(true)
    check normalizeProps(input("single")).control.multiline.isNone
    check normalizeHostProps(input("body", multiline=true), hostCompatible).normalized.control.multiline == some(true)
    discard checkTypedCapabilities("body", NodeKind.input, props, win32Capabilities(), strict)
    var unsupported = win32Capabilities()
    unsupported.controls.excl(cfInputMultiline)
    expect UiError:
      discard checkTypedCapabilities("body", NodeKind.input, props, unsupported)

  test "themed surfaces and quiet buttons are declared per control kind":
    let caps = win32Capabilities(matsuLight)
    for node in [column(@[], variant = "primary"), row(@[], variant = "secondary"),
        button("quiet", variant = "ghost"), input("title", variant="primary"),
        input("body", multiline=true, variant="ghost")]:
      discard checkTypedCapabilities("node", node.kind, normalizeProps(node), caps, strict)
      check normalizeHostProps(node, hostCompatible).normalized.control.variant == normalizeProps(node).control.variant
    expect UiError:
      discard checkTypedCapabilities("node", NodeKind.column,
        normalizeProps(column(@[], variant = "primary")), win32Capabilities(), strict)


suite "native reading presentation":
  test "limited block roles preserve literal unknown text and do not rewrite storage":
    let source = "旧数据 <b>正常</b>\r\n原样一行\r\n\r\n## 小标题\r\n- 清单\r\n> 引文\r\n### 未知标记"
    let blocks = readingBlocks(source)
    check blocks.mapIt(it.role) == @[ReadingRole.paragraph, ReadingRole.heading,
      ReadingRole.listItem, ReadingRole.quote, ReadingRole.paragraph]
    check blocks.mapIt(it.text) == @["旧数据 <b>正常</b>\n原样一行", "小标题", "- 清单", "引文", "### 未知标记"]
    check source.contains("\r\n## 小标题")

  test "a reading node keeps caption and role in the compatible system theme":
    let quote = readingText("字面 <内容> & 正文", ReadingRole.quote)
    let p = normalizeHostProps(quote, hostCompatible).normalized
    check quote.kind == NodeKind.text
    check p.control.readingRole == ReadingRole.quote
    check p.accessibility.label == some("字面 <内容> & 正文")
    check checkTypedCapabilities("quote", NodeKind.text, p, win32Capabilities(systemTheme), strict).len == 0

  test "CJK wrapping uses the buffer width and never breaks a surrogate pair":
    let wide = @[0x4e00'u16, 0xd83d'u16, 0xde00'u16, 0x4e8c'u16, 10'u16, 0x4e09'u16]
    let spans = wrapReading(wide, 2, proc(first, last, width: int): int = min(width, last - first))
    check spans == @[ReadingSpan(start:0, count:1), ReadingSpan(start:1, count:2),
      ReadingSpan(start:3, count:1), ReadingSpan(start:5, count:1)]
    check readingLineDip(ReadingRole.paragraph) == 27.5

  test "long paragraphs are chunked without losing or splitting UTF-8":
    let body = "文字😀".repeat(750)
    let blocks = readingBlocks(body)
    check blocks.len > 1
    check blocks.mapIt(it.text).join("") == body


  test "reading breaks keep common combining marks, emoji join sequences and selectors together":
    # a + combining acute, 中 + supplementary selector, woman + ZWJ + laptop.
    let wide = @[0x61'u16, 0x0301'u16, 0x4e2d'u16, 0xdb40'u16, 0xdd00'u16,
      0xd83d'u16, 0xdc69'u16, 0x200d'u16, 0xd83d'u16, 0xdcbb'u16, 0x6587'u16]
    let spans = wrapReading(wide, 1, proc(first, last, width: int): int = 1)
    check spans == @[ReadingSpan(start:0, count:2), ReadingSpan(start:2, count:3),
      ReadingSpan(start:5, count:5), ReadingSpan(start:10, count:1)]
    let noFit = wrapReading(wide, 1, proc(first, last, width: int): int = 0)
    check noFit == spans

  test "BMP variation selectors and skin tones stay attached when the cluster is oversized":
    let wide = @[0x270c'u16, 0xfe0f'u16, 0xd83c'u16, 0xdffd'u16, 0x6587'u16]
    check wrapReading(wide, 1, proc(first, last, width: int): int = 0) ==
      @[ReadingSpan(start:0, count:4), ReadingSpan(start:4, count:1)]

  test "paragraph chunks use the same boundaries before reading layout":
    let group = "á中󠄀👩‍💻"
    let body = "甲".repeat(511) & group & "乙".repeat(510)
    let blocks = readingBlocks(body)
    check blocks.len == 2
    check blocks[0].text.endsWith("á")
    check blocks[1].text.startsWith("中󠄀👩‍💻")
    check blocks.mapIt(it.text).join("") == body
