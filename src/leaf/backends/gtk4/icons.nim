## The native GtkButton owns focus, accessibility, activation and text. Only
## its 16 DIP icon is drawn, using the same Leaf geometry as the Win32 button.
import std/math
import ../../styles
import ../../ui/icon_paths

const shapes = block:
  var a: array[ButtonIcon,seq[IconPrimitive]]
  for icon in ButtonIcon: a[icon] = iconPrimitives(icon)
  a

{.push cdecl,header:"<cairo.h>",raises:[].}
proc moveTo(c:pointer,x,y:cdouble) {.importc:"cairo_move_to".}
proc lineTo(c:pointer,x,y:cdouble) {.importc:"cairo_line_to".}
proc arc(c:pointer,x,y,r,a,b:cdouble) {.importc:"cairo_arc".}
proc close(c:pointer) {.importc:"cairo_close_path".}
proc fill(c:pointer) {.importc:"cairo_fill".}
proc stroke(c:pointer) {.importc:"cairo_stroke".}
{.pop.}

proc drawIcon*(c:pointer, which:cint) {.cdecl,raises:[].} =
  for p in shapes[ButtonIcon(which)]:
    case p.kind
    of ipPolyline,ipPolygon:
      for i,point in p.points:
        if i==0: moveTo(c,point.x,point.y)
        else: lineTo(c,point.x,point.y)
      if p.kind==ipPolygon: close(c)
    of ipCircle: arc(c,p.cx,p.cy,p.r,0,2*PI)
    of ipRect:
      let r=min(p.rx,min(p.w,p.h)/2)
      arc(c,p.x+p.w-r,p.y+r,r,-PI/2,0)
      arc(c,p.x+p.w-r,p.y+p.h-r,r,0,PI/2)
      arc(c,p.x+r,p.y+p.h-r,r,PI/2,PI)
      arc(c,p.x+r,p.y+r,r,PI,3*PI/2)
      close(c)
    if p.filled: fill(c)
    else: stroke(c)
