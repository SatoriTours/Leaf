## Read-only native block layout. The source stays plain text.
import std/strutils
import ./[core, styles, widgets, reading_wrap]
export ReadingRole

type ReadingBlock* = object
  role*: ReadingRole
  text*: string

const MaxBlockClusters = 512
  # Bound normal native rows. A single joined cluster may exceed this sizing
  # goal; keep it whole using the same limited rules as native wrapping.

proc addBlock(blocks: var seq[ReadingBlock], role: ReadingRole, value: string) =
  var start, pos, count = 0
  while pos < value.len:
    if count == MaxBlockClusters:
      blocks.add(ReadingBlock(role: role, text: value[start ..< pos]))
      start = pos
      count = 0
    pos = nextReadingBoundary(value, pos)
    inc count
  if start < value.len: blocks.add(ReadingBlock(role: role, text: value[start .. ^1]))

proc readingBlocks*(source: string): seq[ReadingBlock] =
  ## Exact line-start markers: "# " and "## " (heading), "- " / "• " (list),
  ## "> " (quote). Blank lines separate blocks; other lines remain literal.
  ## No HTML, Markdown links, inline formatting, or changes to the source.
  var paragraph: string
  template flush() =
    result.addBlock(ReadingRole.paragraph, paragraph)
    paragraph.setLen(0)
  for line in source.splitLines():
    if strutils.strip(line).len == 0: flush()
    elif line.startsWith("# ") and line.len > 2:
      flush()
      result.addBlock(ReadingRole.heading, line[2 .. ^1])
    elif line.startsWith("## ") and line.len > 3:
      flush()
      result.addBlock(ReadingRole.heading, line[3 .. ^1])
    elif (line.startsWith("- ") or line.startsWith("• ")) and
        line.len > (if line[0] == '-': 2 else: "• ".len):
      flush()
      result.addBlock(ReadingRole.listItem, line)
    elif line.startsWith("> ") and line.len > 2:
      flush()
      result.addBlock(ReadingRole.quote, line[2 .. ^1])
    else:
      if paragraph.len > 0: paragraph.add('\n')
      paragraph.add(line)
  flush()

proc readingText*(value: string, role: ReadingRole, key = ""): Node =
  ## STATIC keeps the native caption/accessible text; it is not a text editor.
  ui(NodeKind.text, key=key, text=value, styles=style({"width":"full"}),
    attributes=style({"reading_role": $role}))

proc readingView*(title, source: string, key: string, metadata = ""): Node =
  ## Reuse Leaf's variable-height native viewport. The layout engine measures
  ## each mounted block at its actual width; keyboard scrolling is owned by
  ## the viewport. Native EDIT remains the place to select/copy or edit.
  var blocks = @[ReadingBlock(role: ReadingRole.title, text: title)]
  blocks.add(source.readingBlocks())
  let hasMetadata = metadata.len != 0
  if blocks.len + ord(hasMetadata) > MaxListItems:
    # An existing library may contain a highly repetitive marker on every
    # line. Keep it readable as literal text instead of exceeding the viewport.
    blocks.setLen(1)
    blocks.addBlock(ReadingRole.paragraph, source)
  let count = blocks.len + ord(hasMetadata)
  var keys = newSeq[string](count)
  for i in 0 ..< count: keys[i] = $i
  virtualList(key, keys, proc(i: int): Node =
    if hasMetadata and i == 1:
      return column(@[text(metadata, key="reading-metadata", variant="secondary",
        styles=style({"width":"full", "height":"18"}), singleLine=true)],
        styles=style({"width":"full", "px":"5", "py":"2"}))
    let item = blocks[i - ord(hasMetadata and i > 1)]
    column(@[readingText(item.text, item.role, key="reading-text-" & $i)],
      styles=style({"width":"full", "padding":
        (if item.role == ReadingRole.listItem: "2" else: "5")})),
    estimatedHeight=53, overscan=2,
    styles=style({"width":"full", "height":"full"}))
