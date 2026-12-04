import std/[math,options,os]
import ../../[graphics,gallery_chart_protocol,core]
const header=currentSourcePath.parentDir/"chart.h"
{.push cdecl,header:header,raises:[].}
proc beginFrame(w,h:float64):pointer {.importc:"leaf_chart_begin".}
proc endFrame(v,c:pointer) {.importc:"leaf_chart_end".}
proc showText(c:pointer,text,font:cstring,size:float64) {.importc:"leaf_chart_text".}
proc rgba(c:pointer,r,g,b,a:cdouble) {.importc:"cairo_set_source_rgba".}
proc paintAll(c:pointer) {.importc:"cairo_paint".}
proc moveTo(c:pointer,x,y:cdouble) {.importc:"cairo_move_to".}
proc lineTo(c:pointer,x,y:cdouble) {.importc:"cairo_line_to".}
proc closePath(c:pointer) {.importc:"cairo_close_path".}
proc newPath(c:pointer) {.importc:"cairo_new_path".}
proc rect(c:pointer,x,y,w,h:cdouble) {.importc:"cairo_rectangle".}
proc arc(c:pointer,x,y,r,a,b:cdouble) {.importc:"cairo_arc".}
proc fill(c:pointer) {.importc:"cairo_fill_preserve".}
proc stroke(c:pointer) {.importc:"cairo_stroke".}
proc lineWidth(c:pointer,w:cdouble) {.importc:"cairo_set_line_width".}
{.pop.}

proc checkChart*(f:CanvasFrame) =
  # Chart is not a general interactive Canvas capability.
  if f.isNil or f.viewBox!=some(vec2(ChartWidth,ChartHeight)) or f.focusable:fail("unsupported GTK chart viewport")
  for item in f.interactions:fail("interactive GTK charts are not supported")
  for item in f.transitionDefinitionsInternal:fail("animated GTK charts are not supported")
  for cmd in f.commands:
    case cmd.kind
    of DrawKind.beginGroup,DrawKind.endGroup:fail("grouped GTK chart command")
    of DrawKind.rectangle:
      if cmd.radius!=0:fail("rounded GTK chart rectangle")
    of DrawKind.path:
      if cmd.path.fillRule!=FillRule.nonZero:fail("unsupported GTK chart fill rule")
      for seg in cmd.path.segments:
        if seg.kind==PathSegmentKind.curveTo:fail("curved GTK chart path")
    else:discard

proc drawChart*(v:pointer,f:CanvasFrame) =
  let c=beginFrame(ChartWidth,ChartHeight)
  template color(col:Color) = rgba(c,col.r,col.g,col.b,col.a)
  color(f.background)
  paintAll(c)
  for cmd in f.commands:
    newPath(c)
    case cmd.kind
    of DrawKind.rectangle:rect(c,cmd.position.x,cmd.position.y,cmd.size.x,cmd.size.y)
    of DrawKind.circle:arc(c,cmd.center.x,cmd.center.y,cmd.radius,0,2*PI)
    of DrawKind.line:moveTo(c,cmd.start.x,cmd.start.y);lineTo(c,cmd.finish.x,cmd.finish.y)
    of DrawKind.path:
      for seg in cmd.path.segments:
        case seg.kind
        of PathSegmentKind.moveTo:moveTo(c,seg.first.x,seg.first.y)
        of PathSegmentKind.lineTo:lineTo(c,seg.first.x,seg.first.y)
        of PathSegmentKind.closePath:closePath(c)
        else:discard # rejected in prepare
    of DrawKind.text:
      color(cmd.paint.fill.get)
      moveTo(c,cmd.position.x,cmd.position.y)
      showText(c,cmd.text.cstring,cmd.font.cstring,cmd.fontSize)
      continue
    else:discard
    if cmd.paint.fill.isSome:
      color(cmd.paint.fill.get)
      fill(c)
    if cmd.paint.stroke.isSome:
      color(cmd.paint.stroke.get)
      lineWidth(c,cmd.paint.strokeWidth)
      stroke(c)
  endFrame(v,c)
