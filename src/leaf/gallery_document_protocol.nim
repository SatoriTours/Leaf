## Data-only documents. Byte budgets precede any OS call; positions use LF UTF-16.
import std/[algorithm,options,sets,strutils,tables,unicode]

const
  MaxDocumentBytes* = 128*1024
  MaxDocumentDisplayBytes* = 512*1024
  MaxDocumentLines* = 4096
  MaxDocumentSpans* = 8192
  MaxDiffCells* = 1_500_000
  MaxJsonDepth* = 64
  InlineLookahead = 2048

type
  DocFormat* {.pure.} = enum strong, emphasis, code, heading, quote, link, string, number, literal, added, removed, hidden
  TextRange* = object
    first*,last*:int
  TextSpan* = object
    first*,last*:int
    format*:DocFormat
    target*:string
  DocumentView* = object
    text*:string
    spans*:seq[TextSpan]
  JsonFold* = object
    key*,first*,last*:int
  JsonView* = object
    spans*:seq[TextSpan]
    folds*:seq[JsonFold]
  DocumentMode* {.pure.} = enum text, editor, diff
  EditorLanguage* {.pure.} = enum plain, json
  DocumentProps* = object
    mode*:DocumentMode
    selection*:Option[TextRange]
    spans*:seq[TextSpan]
  DocumentSnapshot* = object
    text*:string
    props*:DocumentProps
  DiffKind* {.pure.} = enum context, added, removed
  DiffLine* = object
    kind*:DiffKind
    oldLine*,newLine*:int
    text*:string
    terminated*:bool

func utf16Length*(text:string):int =
  for r in text.runes:
    result+= (if r.int>0xffff:2 else:1)

func newlineText*(value:string):string =
  value.replace("\r\n","\n").replace("\r","\n")

func documentText*(value:string):string =
  if value.len>MaxDocumentBytes or '\0' in value or validateUtf8(value) != -1:
    raise newException(ValueError,"invalid text or document exceeds 128 KiB")
  result=newlineText(value)
  let breaks=result.count('\n')
  if breaks>MaxDocumentLines or (breaks==MaxDocumentLines and not result.endsWith("\n")):
    raise newException(ValueError,"document exceeds 4096 lines")

func bytePositions(value:string):seq[int] =
  ## Entry -1 means a UTF-16 offset inside one surrogate pair.
  var i=0
  while i<value.len:
    var rune:Rune
    let begin=i
    fastRuneAt(value,i,rune,true)
    result.add(begin)
    if rune.int>0xffff:result.add(-1)
  result.add(value.len)

func validSelection*(text:string,selection:TextRange):bool =
  let coords=bytePositions(text)
  selection.first>=0 and selection.last>=selection.first and selection.last<coords.len and
    coords[selection.first]>=0 and coords[selection.last]>=0

func safeDocumentLink*(text:string):bool =
  if text.len notin 4..1024 or validateUtf8(text) != -1:return false
  for r in text.runes:
    if r.int<=32 or r.int in 127..159 or r.int in 0x202a..0x202e or r.int in 0x2066..0x2069 or
        r.int==0xfeff or unicode.isSpace($r) or r.int in [ord('\\'),ord('<'),ord('>')]:
      return false
  let colon=text.find(':')
  if colon<0:return false
  let scheme=text[0..<colon].toLowerAscii
  let body=text[colon+1..^1]
  case scheme
  of "mailto":
    let at=body.find('@')
    if at<=0 or at>=body.high:return false
    for i,c in body:
      if i==at:continue
      if c notin {'a'..'z','A'..'Z','0'..'9','.','-','_','+'}:return false
    true
  of "http","https":
    if not body.startsWith("//"):return false
    let endHost=body.find({'/','?','#'},2)
    let authority=body[2..<(if endHost<0:body.len else:endHost)]
    if authority.len==0:return false
    let host=authority.split(':',1)
    if host[0].len==0 or host[0][0] in {'.','-'} or host[0][^1] in {'.','-'}:return false
    for c in host[0]:
      if c notin {'a'..'z','A'..'Z','0'..'9','-','.'}:return false
    if host.len==2:
      if host[1].len notin 1..5:return false
      for c in host[1]:
        if c notin {'0'..'9'}:return false
      if parseInt(host[1]) notin 1..65535:return false
    var i=0
    while i<body.len:
      if body[i]=='%':
        if i+2>=body.len or body[i+1] notin HexDigits or body[i+2] notin HexDigits:return false
        let value=parseHexInt(body[i+1..i+2])
        if value<=32 or value in {92,127}:return false
        i+=2
      inc i
    true
  else:false

proc span(spans:var seq[TextSpan],first,last:int,format:DocFormat,target="") =
  if last<=first:return
  if spans.len>=MaxDocumentSpans:raise newException(ValueError,"document format budget exceeded")
  spans.add(TextSpan(first:first,last:last,format:format,target:target))

proc formatted(view:var DocumentView,cursor:var int,value:string) =
  view.text.add(value)
  cursor+=utf16Length(value)

proc inline(view:var DocumentView,cursor:var int,text:string) =
  if '<' in text: # HTML-looking source is literal, including incidental delimiters.
    view.formatted(cursor,text)
    return
  var i=0
  var pending=0
  while i<text.len:
    var delim=""
    var format=DocFormat.emphasis
    var last= -1
    var body=""
    var target=""
    let limit=min(text.high,i+InlineLookahead)
    if text[i]=='[':
      let endLabel=text.find("](",i+1,limit)
      if endLabel>i+1:
        let endTarget=text.find(')',endLabel+2,limit)
        if endTarget>endLabel+2:
          target=text[endLabel+2..<endTarget]
          if '(' notin target and safeDocumentLink(target):
            body=text[i+1..<endLabel]
            format=DocFormat.link
            last=endTarget+1
          else:
            # An unsupported link is fully literal; do not parse its title/URL.
            i=endTarget+1
            continue
    elif text[i] in {'*','_','`'}:
      if text[i]=='`':delim="`";format=DocFormat.code
      elif i+1<text.len and text[i+1]==text[i]:
        delim=text[i..i+1];format=DocFormat.strong
      else:delim= $text[i]
      let begin=i+delim.len
      let closing=text.find(delim,begin,limit)
      if closing>begin:
        body=text[begin..<closing]
        last=closing+delim.len
      elif delim.len==2:
        i+=2
        continue
    if last>=0:
      view.formatted(cursor,text[pending..<i])
      let first=cursor
      view.formatted(cursor,body)
      view.spans.span(first,cursor,format,target)
      i=last
      pending=i
    else:inc i
  view.formatted(cursor,text[pending..^1])

func startsRtf(source:string):bool =
  # Only detect a document header; never parse control words or strip the preamble.
  var first=0
  while first<source.len:
    let begin=first
    var rune:Rune
    fastRuneAt(source,first,rune,true)
    if rune.int!=0xfeff and not rune.isWhiteSpace:
      first=begin
      break
  const marker="{\\rtf"
  first+marker.len<source.len and
    source[first..<first+marker.len].toLowerAscii==marker and
    source[first+marker.len] in {'0'..'9'}

proc markdownView*(value:string):DocumentView =
  let source=documentText(value)
  if startsRtf(source):return DocumentView(text:source)
  let lines=source.split('\n')
  var i=0
  var cursor=0
  while i<lines.len:
    var line=lines[i]
    if line.startsWith("```") and line notin ["```","```json"]:
      # Unsupported fences obey literal preservation rather than interpreting
      # any marker within their (possibly unfinished) bodies.
      var last=i+1
      while last<lines.len and lines[last]!="```":inc last
      let finish=min(last,lines.high)
      result.formatted(cursor,lines[i..finish].join("\n"))
      if finish<lines.high:result.formatted(cursor,"\n")
      i=finish+1
      continue
    if line in ["```","```json"]:
      var closing=i+1
      while closing<lines.len and lines[closing]!="```":inc closing
      if closing<lines.len:
        let start=cursor
        for j in i+1..<closing:
          result.formatted(cursor,lines[j] & (if j+1<closing:"\n" else:""))
        result.spans.span(start,cursor,DocFormat.code)
        i=closing
        if i<lines.high:result.formatted(cursor,"\n")
        inc i
        continue
      # Preserve unfinished fenced source rather than stripping markers.
      result.formatted(cursor,lines[i..^1].join("\n"))
      break
    var format=none(DocFormat)
    var hashes=0
    while hashes<line.len and line[hashes]=='#':inc hashes
    if hashes in 1..6 and hashes<line.len and line[hashes]==' ':
      line=line[hashes+1..^1]
      format=some(DocFormat.heading)
    elif line.startsWith("> "):
      line=line[2..^1]
      format=some(DocFormat.quote)
      result.formatted(cursor,"│ ")
    elif line.startsWith("- ") or line.startsWith("* "):
      line=line[2..^1]
      result.formatted(cursor,"• ")
    let start=cursor
    result.inline(cursor,line)
    if format.isSome:result.spans.span(start,cursor,format.get)
    if i<lines.high:result.formatted(cursor,"\n")
    inc i

proc analyzeJson*(value:string):JsonView =
  let text=documentText(value)
  var i=0
  var cursor=0
  var lastBreak= -1
  var stack:seq[tuple[c:char,key,afterBreak:int]]
  while i<text.len:
    let begin=i
    let start=cursor
    var style=none(DocFormat)
    case text[i]
    of '{','[':
      if stack.len>=MaxJsonDepth:raise newException(ValueError,"JSON nesting exceeds 64")
      stack.add((text[i],cursor,-1))
      inc i
    of '}',']':
      if stack.len!=0:
        let top=stack[^1]
        if (top.c=='{' and text[i]=='}') or (top.c=='[' and text[i]==']'):
          discard stack.pop()
          var clean=true
          var b=i-1
          while b>=0 and text[b]!='\n':
            if text[b] notin {' ','\t'}:clean=false;break
            dec b
          if clean and top.afterBreak>=0 and lastBreak+1>top.afterBreak:
            result.folds.add(JsonFold(key:top.key,first:top.afterBreak,last:lastBreak+1))
        else:stack.setLen(0)
      inc i
    of '\n':
      lastBreak=cursor
      if stack.len>0 and stack[^1].afterBreak<0:stack[^1].afterBreak=cursor+1
      inc i
    of '"':
      style=some(DocFormat.string)
      inc i
      while i<text.len and text[i]!='\n':
        if text[i]=='\\' and i+1<text.len and text[i+1]!='\n':i+=2
        elif text[i]=='"':inc i;break
        else:inc i
    of '-','0'..'9':
      style=some(DocFormat.number)
      inc i
      while i<text.len and text[i] in {'0'..'9','e','E','+','-','.'}:inc i
    of 'a'..'z','A'..'Z','_':
      while i<text.len and text[i] in {'a'..'z','A'..'Z','_','0'..'9'}:inc i
      if text[begin..<i] in ["true","false","null"]:style=some(DocFormat.literal)
    else:
      var unused:Rune
      fastRuneAt(text,i,unused,true)
    cursor+=utf16Length(text[begin..<i])
    if style.isSome:result.spans.span(start,cursor,style.get)
  result.folds.sort(proc(a,b:JsonFold):int=cmp(a.key,b.key))

proc hiddenSpans*(folds:openArray[JsonFold],keys:openArray[int]):seq[TextSpan] =
  let wanted=toHashSet(keys)
  if wanted.len!=keys.len:raise newException(ValueError,"duplicate fold key")
  var found=0
  for f in folds:
    if f.key in wanted:
      inc found
      if result.len>0 and f.first<=result[^1].last:result[^1].last=max(result[^1].last,f.last)
      else:result.span(f.first,f.last,DocFormat.hidden)
  if found!=keys.len:raise newException(ValueError,"unknown fold key")

proc literalSearch*(value,query:string,fromPos:int,backward=false,matchCase=true,
    hidden:openArray[TextSpan]=[]):Option[TextRange] =
  ## ASCII case-insensitive when requested; non-ASCII is compared exactly.
  ## No wrap. The current match is excluded by using its far edge for next.
  let text=documentText(value)
  if query.len==0:return
  if query.len>1024 or validateUtf8(query) != -1 or '\0' in query:
    raise newException(ValueError,"invalid search query")
  let coords=bytePositions(text)
  if fromPos notin 0..<coords.len or coords[fromPos]<0:
    raise newException(ValueError,"search start is not a UTF-16 boundary")
  let hay=if matchCase:text else:text.toLowerAscii
  let needle=if matchCase:newlineText(query) else:newlineText(query).toLowerAscii
  let length=utf16Length(needle)
  if hidden.len>MaxDocumentSpans:raise newException(ValueError,"hidden search budget exceeded")
  var endHidden=0
  for span in hidden:
    if span.format!=DocFormat.hidden or span.first<endHidden or span.last<=span.first or
        span.last>=coords.len or coords[span.first]<0 or coords[span.last]<0:
      raise newException(ValueError,"invalid folded search interval")
    endHidden=span.last
  var byte=0
  var hide=0
  for i,needleStart in coords:
    if needleStart<0:continue
    if backward and i+length>fromPos:break
    if not backward and i<fromPos:continue
    while hide<hidden.len and hidden[hide].last<=i:inc hide
    if hide<hidden.len and hidden[hide].first<i+length:continue
    if needleStart<byte:continue
    byte=hay.find(needle,needleStart)
    if byte<0:break
    if byte==needleStart:
      result=some(TextRange(first:i,last:i+length))
      if not backward:return

type SourceLine=tuple[text:string,terminated:bool]
func sourceLines(value:string):seq[SourceLine] =
  var fromIndex=0
  for i,c in value:
    if c=='\n':
      result.add((value[fromIndex..<i],true))
      fromIndex=i+1
  if fromIndex<value.len:result.add((value[fromIndex..^1],false))

proc diffLines*(before,after:string):seq[DiffLine] =
  let a=sourceLines(documentText(before))
  let b=sourceLines(documentText(after))
  var first=0
  var x=a.len
  var y=b.len
  template emit(kindValue:DiffKind,j,k:int,row:SourceLine) =
    result.add(DiffLine(kind:kindValue,oldLine:j,newLine:k,text:row.text,terminated:row.terminated))
  while first<min(x,y) and a[first]==b[first]:
    emit(DiffKind.context,first+1,first+1,a[first])
    inc first
  while x>first and y>first and a[x-1]==b[y-1]:dec x;dec y
  var j=first
  var k=first
  if x==first or y==first:
    while j<x:emit(DiffKind.removed,j+1,0,a[j]);inc j
    while k<y:emit(DiffKind.added,0,k+1,b[k]);inc k
  else:
    let stride=y-first+1
    let cells=(x-first+1)*stride
    if cells>MaxDiffCells:raise newException(ValueError,"diff work exceeds 1500000 cells")
    var matrix=newSeq[uint16](cells)
    # Compare interned lines so long shared prefixes don't multiply by cell count.
    var intern:Table[SourceLine,int]
    var left=newSeq[int](x-first)
    var right=newSeq[int](y-first)
    for i,row in a[first..<x]:left[i]=intern.mgetOrPut(row,intern.len+1)
    for i,row in b[first..<y]:right[i]=intern.mgetOrPut(row,intern.len+1)
    for p in countdown(left.high,0):
      for q in countdown(right.high,0):
        let n=p*stride+q
        matrix[n]=if left[p]==right[q]:1+matrix[n+stride+1]
          else:max(matrix[n+stride],matrix[n+1])
    while j<x or k<y:
      let n=(j-first)*stride+k-first
      if j<x and k<y and left[j-first]==right[k-first]:
        emit(DiffKind.context,j+1,k+1,a[j]);inc j;inc k
      elif k==y or (j<x and matrix[n+stride]>=matrix[n+1]):
        emit(DiffKind.removed,j+1,0,a[j]);inc j
      else:
        emit(DiffKind.added,0,k+1,b[k]);inc k
  while x<a.len:
    emit(DiffKind.context,x+1,y+1,a[x])
    inc x;inc y

proc diffDocument*(before,after:string):DocumentView =
  var cursor=0
  for row in diffLines(before,after):
    let first=cursor
    let old=if row.oldLine==0:"–" else: $row.oldLine
    let now=if row.newLine==0:"–" else: $row.newLine
    let caption=case row.kind
      of DiffKind.context:"上下文"
      of DiffKind.added:"新增"
      of DiffKind.removed:"删除"
    result.formatted(cursor,old & " / " & now & "  " & caption & " | " & row.text)
    if row.kind!=DiffKind.context:
      if not row.terminated:result.formatted(cursor," 〔无结尾换行〕")
      result.spans.span(first,cursor,(if row.kind==DiffKind.added:DocFormat.added else:DocFormat.removed))
    result.formatted(cursor,"\n")
  if result.text.len==0:result.text="两个文本均为空"
  if result.text.len>MaxDocumentDisplayBytes:raise newException(ValueError,"diff display exceeds 512 KiB")

proc validateDocumentProps*(text:string,props:DocumentProps) =
  if text.len>MaxDocumentDisplayBytes or '\0' in text or '\r' in text or validateUtf8(text) != -1 or
      props.spans.len>MaxDocumentSpans:raise newException(ValueError,"invalid display/document budget")
  let positions=bytePositions(text)
  proc boundary(i:int):bool = i in 0..<positions.len and positions[i]>=0
  if props.selection.isSome:
    let selected=props.selection.get
    if selected.first>selected.last or not boundary(selected.first) or not boundary(selected.last):
      raise newException(ValueError,"invalid UTF-16 range")
  var endHidden=0
  for span in props.spans:
    if span.first>=span.last or not boundary(span.first) or not boundary(span.last):
      raise newException(ValueError,"invalid rich text span")
    if span.format==DocFormat.link:
      if props.mode!=DocumentMode.text or not safeDocumentLink(span.target):
        raise newException(ValueError,"unsafe link metadata")
    elif span.target!="":raise newException(ValueError,"target requires a link")
    if span.format==DocFormat.hidden:
      if props.mode!=DocumentMode.editor or span.first<endHidden:
        raise newException(ValueError,"editor folds must be ordered and disjoint")
      endHidden=span.last

func documentDisplayMatches*(accepted:DocumentSnapshot,applied:Option[DocumentSnapshot],
    nativeText:string):bool =
  ## Native text must already be normalized to LF, like the accepted value.
  accepted.props.mode==DocumentMode.text and applied.isSome and
    applied.get==accepted and nativeText==accepted.text

func documentLinkTarget*(accepted:DocumentSnapshot,applied:Option[DocumentSnapshot],
    nativeText:string,range:TextRange):string =
  if not documentDisplayMatches(accepted,applied,nativeText) or not validSelection(accepted.text,range):return
  for span in accepted.props.spans:
    if span.format==DocFormat.link and span.first<=range.first and range.last<=span.last and
        range.first<span.last and safeDocumentLink(span.target):return span.target
