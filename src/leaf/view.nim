## Indented UI descriptions, expanded into the ordinary typed constructors.
import std/macros
import ./[core, view_ast]

template rootNode(content: Node): Node = content

macro view*(body: untyped): untyped =
  ## Exactly one root component. Properties use `name: value`; event blocks
  ## use `onClick(e): ...`. Nested layouts accept ordinary Nim if/for/case.
  newCall(bindSym"rootNode", expandNode(viewRoot(body, "view")))

macro views*(body: untyped): untyped =
  ## A sequence of sibling components, for existing collection-based APIs.
  body.expectKind(nnkStmtList)
  nodeChildren(body)
