## Indented UI descriptions, expanded into the ordinary typed constructors.
import std/macros
import ./[widgets,view_ast]

proc component(node: NimNode): NimNode

template appendChild(children: var seq[Node], content: untyped) =
  when typeof(content) is void:
    content
  else:
    children.add(content)

template rootNode(content: Node): Node = content

proc collect(body,children:NimNode):NimNode =
  collectChildren(body,children,bindSym"appendChild",component)

proc component(node: NimNode): NimNode =
  if node.kind notin {nnkCall, nnkCommand} or node.len < 2 or
      node[^1].kind != nnkStmtList:
    return node
  if node[0].eqIdent("canvas"): return node
  let call = newCall(node[0])
  call.copyLineInfo(node)
  for i in 1..<node.len - 1: call.add(node[i])
  let container = node[0].kind == nnkIdent and
    (node[0].eqIdent("column") or node[0].eqIdent("row"))
  var content = newStmtList()
  var explicitChildren = false
  var explicitStyles = hasStylesArg(call)
  var layoutStyles = newTree(nnkTableConstr)
  var seenLayout: seq[string]
  for statement in node[^1]:
    if statement.kind == nnkCommentStmt: continue
    if property(statement):
      if statement[0].eqIdent("styles"): explicitStyles = true
      if container and statement.len == 2 and isContainerLayoutProperty(statement[0]):
        let propName = canonicalLayoutPropName(statement[0])
        if propName in seenLayout: error("duplicate property: " & propName, statement)
        seenLayout.add(propName)
        layoutStyles.add(layoutStyleEntry(statement))
        continue
      var arg = argument(statement)
      if statement.len == 2 and isSlotProperty(statement[0]) and
          arg[1].kind in {nnkCall, nnkCommand} and arg[1].len >= 2 and
          arg[1][^1].kind == nnkStmtList:
        arg[1] = component(arg[1])
      for existing in call:
        if existing.kind == nnkExprEqExpr and existing[0].eqIdent(arg[0]):
          error("duplicate property: " & arg[0].strVal, statement)
      call.add(arg)
      if statement[0].eqIdent("children"): explicitChildren = true
    else:
      content.add(statement)
  if layoutStyles.len > 0:
    if explicitStyles:
      error("use layout properties or styles, not both on the same node", node)
    call.add(newTree(nnkExprEqExpr, ident"styles",
      newCall(bindSym"style", layoutStyles)))
  if explicitChildren and content.len > 0:
    error("use either children: or nested components", node)
  if content.len == 0 and (not container or explicitChildren): return call
  let children = genSym(nskVar, "children")
  let body = newStmtList()
  body.add quote do:
    var `children`: seq[Node] = @[]
  body.add(collect(content, children))
  call.add(newTree(nnkExprEqExpr, ident"children", children))
  body.add(call)
  result = newBlockStmt(body)

macro view*(body: untyped): untyped =
  ## Exactly one root component. Properties use `name: value`; event blocks
  ## use `onClick(e): ...`. Nested layouts accept ordinary Nim if/for/case.
  body.expectKind(nnkStmtList)
  var roots: seq[NimNode]
  for node in body:
    if node.kind != nnkCommentStmt: roots.add(node)
  if roots.len != 1: error("view needs exactly one root component", body)
  if property(roots[0]): error("view needs a component, not a property", roots[0])
  result = newCall(bindSym"rootNode", component(roots[0]))

macro views*(body: untyped): untyped =
  ## A sequence of sibling components, for existing collection-based APIs.
  body.expectKind(nnkStmtList)
  let children = genSym(nskVar, "children")
  let statements = newStmtList()
  statements.add quote do:
    var `children`: seq[Node] = @[]
  statements.add(collect(body, children))
  statements.add(children)
  result = newBlockStmt(statements)
