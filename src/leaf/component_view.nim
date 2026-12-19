## The existing view property/control-flow syntax with explicit component children.
import std/macros
import ./[view_ast, component_description]

template appendDescription(children: var seq[UiDescription], content: untyped) =
  when typeof(content) is void: content
  else: children.add(toDescription(content))

proc expandDescription(node: NimNode): NimNode =
  if not isViewBlock(node): return newCall(bindSym"toDescription", node)
  let view = parseViewCall(node)
  let call = view.withSlots(expandDescription)
  if not view.nested:
    let desc = newCall(bindSym"toDescription", call)
    if view.slots.len == 0: return desc
    let fallback = newCall(bindSym"toDescription", nodeCall(view))
    return quote do:
      when compiles(`desc`): `desc`
      else: `fallback`

  let children = genSym(nskVar, "descriptions")
  let body = newStmtList()
  body.add quote do:
    var `children`: seq[UiDescription] = @[]
  body.add(collectChildren(view.content, children, bindSym"appendDescription", expandDescription))
  if view.container:
    call.add(newTree(nnkExprEqExpr, ident"children", newTree(nnkPrefix, ident"@", newTree(nnkBracket))))
    body.add(newCall(bindSym"hostShell", call, children))
    return newBlockStmt(body)

  # Probe only the constructor so a mistake in the children still points to
  # the original expression rather than selecting a different overload.
  let probe = call.copyNimTree()
  let probeArg = genSym(nskVar, "probeDescs")
  probe.add(newTree(nnkExprEqExpr, ident"children", probeArg))
  call.add(newTree(nnkExprEqExpr, ident"children", children))
  body.add(newCall(bindSym"toDescription", call))
  let desc = newBlockStmt(body)
  let fallback = newCall(bindSym"toDescription", nodeCall(view))
  result = quote do:
    when compiles((block:
      var `probeArg`: seq[UiDescription] = @[]
      discard toDescription(`probe`))):
      `desc`
    else:
      `fallback`

macro componentView*(body: untyped): untyped =
  expandDescription(viewRoot(body, "componentView"))
