## Page-local USER32 carrier geometry. Coordinates stay absolute until the
## native placement pass: round each shared edge before subtracting origins.
import std/tables
import ../../[backend, native_layout]

type
  PixelBox* = tuple[left, top, right, bottom: int]
  VisibleCarrier* = object
    bounds*: PixelBox
    parts*: seq[PixelBox]  ## Rectangular pieces of an exact union, not its hull.

func contains(a, b: PixelBox): bool =
  a.left <= b.left and a.top <= b.top and a.right >= b.right and a.bottom >= b.bottom

proc includePart(c: var VisibleCarrier, r: PixelBox) =
  if r.right <= r.left or r.bottom <= r.top: return
  if c.parts.len == 0 or r.contains(c.bounds):
    c.bounds = r
    c.parts.setLen(0)
  elif c.parts[0].contains(r): return
  else:
    c.bounds = (min(c.bounds.left, r.left), min(c.bounds.top, r.top),
      max(c.bounds.right, r.right), max(c.bounds.bottom, r.bottom))
  c.parts.add(r)

func exposed(box: LayoutBox, dpi: int): PixelBox =
  let x = max(box.rect.x, box.clip.x)
  let y = max(box.rect.y, box.clip.y)
  let right = min(box.rect.x + box.rect.width, box.clip.x + box.clip.width)
  let bottom = min(box.rect.y + box.rect.height, box.clip.y + box.clip.height)
  if right <= x or bottom <= y: return
  # Use the original boundary coordinates rather than recomputing a width.
  let start = pixelEdges(DipRect(x: x, y: y), dpi)
  let finish = pixelEdges(DipRect(x: right, y: bottom), dpi)
  (start.left, start.top, finish.left, finish.top)

proc visibleCarriers*(boxes: openArray[LayoutBox],
    nodes: Table[NodeHandle, MountedEntity], dpi: int): Table[NodeHandle, VisibleCarrier] =
  # Reverse preorder completes a child's footprint before adding it to its
  # visible parent. A hidden child contributes only its own exposed rectangle.
  for i in countdown(boxes.high, 0):
    let box = boxes[i]
    let e = nodes[box.handle]
    let visible = e.props.layout.visibleOverflow
    let toParent = e.parent != NoHandle and nodes[e.parent].props.layout.visibleOverflow
    if not (visible or toParent): continue
    let own = exposed(box, dpi)
    if visible:
      result.mgetOrPut(e.handle, VisibleCarrier()).includePart(own)
      if toParent:
        let parts = result[e.handle].parts
        for part in parts: result.mgetOrPut(e.parent, VisibleCarrier()).includePart(part)
    elif toParent:
      result.mgetOrPut(e.parent, VisibleCarrier()).includePart(own)
