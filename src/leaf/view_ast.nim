## Shared AST vocabulary for view and componentView; no runtime state.
import std/macros
import ./core

const Properties = [
  "key", "styles", "children", "child", "disabled", "variant", "placeholder",
  "onClick", "onChange", "onSubmit", "keys", "builder", "rowHeight",
  "estimatedHeight", "overscan", "gap", "padding", "px", "py",
  "height", "width", "align", "justify", "flex",
  "color", "size", "value", "checked", "label", "heading", "description",
  "title", "subtitle", "sidebar", "sidebarWidth", "content", "contentPx",
  "contentPy", "actions", "action", "control", "trailing", "active",
  "selected", "icon", "badge", "meta"
]

const SlotProperties* = [
  "sidebar", "content", "child", "control", "action", "trailing"
]

const ContainerLayoutProperties* = [
  "padding", "px", "py", "gap", "width", "height", "align", "justify"
]

proc isSlotProperty*(name: NimNode): bool =
  if name.kind != nnkIdent: return false
  for slot in SlotProperties:
    if name.eqIdent(slot): return true

proc isContainerLayoutProperty*(name: NimNode): bool =
  if name.kind != nnkIdent: return false
  for prop in ContainerLayoutProperties:
    if name.eqIdent(prop): return true

proc canonicalLayoutPropName*(name: NimNode): string =
  for prop in ContainerLayoutProperties:
    if name.eqIdent(prop): return prop
  name.strVal

proc layoutStyleEntry*(statement: NimNode): NimNode =
  if statement[^1].len != 1: error("a layout property takes one value", statement)
  let propName = canonicalLayoutPropName(statement[0])
  var value = statement[^1][0]
  if propName in ["width", "height"] and value.eqIdent("fill"):
    value = newLit("full")
  newTree(nnkExprColonExpr, newLit(propName), newCall(bindSym"$", value))

proc addLayoutStyle*(styles, statement: NimNode) =
  let entry = layoutStyleEntry(statement)
  let name = entry[0].strVal
  for existing in styles:
    if existing[0].strVal == name: error("duplicate property: " & name, statement)
  styles.add(entry)

proc hasStylesArg*(call: NimNode): bool =
  for arg in call:
    if arg.kind == nnkExprEqExpr and arg[0].eqIdent("styles"):
      return true

proc property*(node: NimNode): bool =
  if node.kind notin {nnkCall, nnkCommand} or node.len < 2 or
      node[^1].kind != nnkStmtList or node[0].kind != nnkIdent:
    return false
  if node.len != 2:
    return node.len == 3 and node[1].kind == nnkIdent and
      (node[0].eqIdent("onClick") or node[0].eqIdent("onChange") or
       node[0].eqIdent("onSubmit"))
  for name in Properties:
    if node[0].eqIdent(name): return true

proc expression(body: NimNode): NimNode =
  if body.len == 1: body[0] else: newBlockStmt(body)

proc argument*(node: NimNode): NimNode =
  var value: NimNode
  if node.len == 3:
    node[1].expectKind(nnkIdent)
    value = newProc(params = @[newEmptyNode(), newIdentDefs(node[1], bindSym"Event")],
      body = node[^1], procType = nnkLambda)
  else:
    if node.len != 2: error("a property takes one value", node)
    value = expression(node[^1])
    if node[0].eqIdent("styles") and value.kind == nnkTableConstr:
      value = newCall(bindSym"style", value)
  newTree(nnkExprEqExpr, node[0], value)

proc collectChildren*(body, children, append: NimNode, expand: proc(node:NimNode):NimNode): NimNode =
  result = newStmtList()
  for statement in body:
    case statement.kind
    of nnkForStmt, nnkWhileStmt, nnkBlockStmt:
      let expanded = statement.copyNimTree()
      expanded[^1] = collectChildren(statement[^1], children, append, expand)
      result.add(expanded)
    of nnkIfStmt, nnkWhenStmt, nnkCaseStmt:
      let expanded = statement.copyNimTree()
      for i in 0..<expanded.len:
        if expanded[i].kind in {nnkElifBranch, nnkElse, nnkOfBranch}:
          expanded[i][^1] = collectChildren(statement[i][^1], children, append, expand)
      result.add(expanded)
    of nnkLetSection, nnkVarSection, nnkConstSection, nnkCommentStmt,
        nnkAsgn, nnkDiscardStmt, nnkBreakStmt, nnkContinueStmt, nnkRaiseStmt:
      result.add(statement)
    else:
      if property(statement):
        error("properties must be directly inside a component", statement)
      result.add(newCall(append, children, expand(statement)))


type ViewCall* = object
  call: NimNode
  content*: NimNode
  slots*: seq[int]
  container*, nested*: bool

proc viewRoot*(body: NimNode, name: string): NimNode =
  body.expectKind(nnkStmtList)
  for node in body:
    if node.kind == nnkCommentStmt: continue
    if result != nil: error(name & " needs exactly one root component", body)
    result = node
  if result == nil: error(name & " needs exactly one root component", body)
  if property(result): error(name & " needs a component, not a property", result)

proc isViewBlock*(node: NimNode): bool =
  node.kind in {nnkCall, nnkCommand} and node.len >= 2 and
    node[^1].kind == nnkStmtList and not node[0].eqIdent("canvas")

proc parseViewCall*(node: NimNode): ViewCall =
  ## Defer slot expansion until we know whether the constructor takes Nodes
  ## or descriptions. Positional arguments and event bodies stay ordinary Nim.
  result.call = newCall(node[0])
  result.call.copyLineInfo(node)
  for i in 1..<node.len - 1: result.call.add(node[i])
  result.container = node[0].kind == nnkIdent and
    (node[0].eqIdent("column") or node[0].eqIdent("row"))
  result.content = newStmtList()
  var explicitChildren = false
  let layout = newTree(nnkTableConstr)
  for statement in node[^1]:
    if statement.kind == nnkCommentStmt: continue
    if not property(statement):
      result.content.add(statement)
      continue
    if result.container and statement.len == 2 and isContainerLayoutProperty(statement[0]):
      layout.addLayoutStyle(statement)
      continue
    let arg = argument(statement)
    for existing in result.call:
      if existing.kind == nnkExprEqExpr and existing[0].eqIdent(arg[0]):
        error("duplicate property: " & arg[0].strVal, statement)
    if statement.len == 2 and isSlotProperty(arg[0]) and isViewBlock(arg[1]):
      result.slots.add(result.call.len)
    result.call.add(arg)
    if arg[0].eqIdent("children"): explicitChildren = true
  if layout.len > 0:
    if hasStylesArg(result.call):
      error("use layout properties or styles, not both on the same node", node)
    result.call.add(newTree(nnkExprEqExpr, ident"styles", newCall(bindSym"style", layout)))
  if explicitChildren and result.content.len > 0:
    error("use either children: or nested components", node)
  result.nested = result.content.len > 0 or (result.container and not explicitChildren)

proc withSlots*(view: ViewCall, expand: proc(node: NimNode): NimNode): NimNode =
  result = view.call.copyNimTree()
  for i in view.slots: result[i][1] = expand(result[i][1])

template appendNode(children: var seq[Node], content: untyped) =
  when typeof(content) is void: content
  else: children.add(content)

proc expandNode*(node: NimNode): NimNode

proc nodeChildren*(content: NimNode, call: NimNode = nil): NimNode =
  let children = genSym(nskVar, "children")
  let body = newStmtList()
  body.add quote do:
    var `children`: seq[Node] = @[]
  body.add(collectChildren(content, children, bindSym"appendNode", expandNode))
  if call == nil:
    body.add(children)
  else:
    call.add(newTree(nnkExprEqExpr, ident"children", children))
    body.add(call)
  newBlockStmt(body)

proc nodeCall*(view: ViewCall): NimNode =
  let call = view.withSlots(expandNode)
  if view.nested: nodeChildren(view.content, call) else: call

proc expandNode*(node: NimNode): NimNode =
  if isViewBlock(node): nodeCall(parseViewCall(node)) else: node
