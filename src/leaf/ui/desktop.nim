## Desktop layout and shell templates composed from existing native primitives.
## Reuses standard UI roles, surface variants, axial padding (px/py) and spacer()
## without introducing new NodeKind values, UiRole values or OS window classes.
import std/[math, unicode]
from ../styles import MaxStyleNumber, ButtonIcon
import ../[core, widgets, ui_contract, component_description]

proc uiAttrs(role: UiRole, variant = UiVariant.default,
    size = UiSize.normal): Styles =
  style({"ui_role": $role, "ui_variant": $variant, "ui_size": $size,
    "ui_invalid": "false", "ui_loading": "false"})

proc checkFiniteRange(name: string, value, low, high: float64) =
  if classify(value) in {fcNan, fcInf, fcNegInf} or value < low or value > high:
    fail(name & " must be finite and in " & $low & ".." & $high)

proc checkNonBlank(name, value: string) =
  if value.len == 0 or value.isSpace:
    fail(name & " requires non-empty text")

proc subKey(parent, suffix: string): string =
  if parent.len == 0: "" else: parent & "-" & suffix

proc uiTitle(value: string, key = ""): Node =
  core.ui(NodeKind.text, key = key, text = value,
    styles = style({"width": "full"}), attributes = uiAttrs(UiRole.cardTitle))

proc uiDesc(value: string, key = ""): Node =
  core.ui(NodeKind.text, key = key, text = value,
    styles = style({"width": "full"}), attributes = uiAttrs(UiRole.cardDescription))

proc uiLabel(value: string, key = ""): Node =
  core.ui(NodeKind.text, key = key, text = value,
    styles = style({"width": "full"}),
    attributes = uiAttrs(UiRole.label))

proc uiFieldDesc(value: string, key = ""): Node =
  core.ui(NodeKind.text, key = key, text = value,
    styles = style({"width": "full"}),
    attributes = uiAttrs(UiRole.fieldDescription))

proc uiBadge(value: string, variant = UiVariant.secondary): Node =
  core.ui(NodeKind.tag, text = value, styles = style({"height": "22"}),
    attributes = uiAttrs(UiRole.badge, variant))

proc uiRule(): Node =
  core.ui(NodeKind.separator, styles = style({"width": "full", "height": "1"}),
    attributes = uiAttrs(UiRole.separator))

proc shellSidebar(sidebarWidth: float64, key: string): Node =
  checkFiniteRange("sidebarWidth", sidebarWidth, 120.0, MaxStyleNumber)
  column(@[], key = subKey(key, "sidebar"), variant = "secondary",
    styles = style({"width": $sidebarWidth, "height": "full",
      "px": "12", "py": "12", "gap": "8"}))

proc shellContent(contentPx, contentPy, gap: float64, key: string): Node =
  checkFiniteRange("contentPx", contentPx, 0.0, MaxStyleNumber)
  checkFiniteRange("contentPy", contentPy, 0.0, MaxStyleNumber)
  checkFiniteRange("gap", gap, 0.0, MaxStyleNumber)
  column(@[], key = subKey(key, "content"),
    styles = style({"width": "full", "height": "full",
      "px": $contentPx, "py": $contentPy, "gap": $gap}))

proc shellRoot(key: string): Node =
  row(@[], key = key, styles = style({"width": "full", "height": "full", "gap": "1"}))

proc appShell*(sidebar, content: Node, key = "", sidebarWidth = 220.0,
    contentPx = 24.0, contentPy = 20.0, gap = 16.0): Node =
  ## Two-pane desktop application shell with a fixed-width sidebar surface and
  ## a flexible workspace pane.
  if sidebar == nil: fail("appShell requires a sidebar")
  if content == nil: fail("appShell requires content")
  checkFiniteRange("sidebarWidth", sidebarWidth, 120.0, MaxStyleNumber)
  checkFiniteRange("contentPx", contentPx, 0.0, MaxStyleNumber)
  checkFiniteRange("contentPy", contentPy, 0.0, MaxStyleNumber)
  checkFiniteRange("gap", gap, 0.0, MaxStyleNumber)
  row(@[
    column(@[sidebar], key = subKey(key, "sidebar"), variant = "secondary",
      styles = style({"width": $sidebarWidth, "height": "full",
        "px": "12", "py": "12", "gap": "8"})),
    column(@[content], key = subKey(key, "content"),
      styles = style({"width": "full", "height": "full",
        "px": $contentPx, "py": $contentPy, "gap": $gap}))],
    key = key, styles = style({"width": "full", "height": "full", "gap": "1"}))

proc appShell*(sidebar: Node, children: seq[Node], key = "",
    sidebarWidth = 220.0, contentPx = 24.0, contentPy = 20.0,
    gap = 16.0): Node =
  ## View-friendly overload accepting nested workspace children directly.
  if sidebar == nil: fail("appShell requires a sidebar")
  for child in children:
    if child == nil: fail("appShell content cannot contain a nil child")
  checkFiniteRange("sidebarWidth", sidebarWidth, 120.0, MaxStyleNumber)
  checkFiniteRange("contentPx", contentPx, 0.0, MaxStyleNumber)
  checkFiniteRange("contentPy", contentPy, 0.0, MaxStyleNumber)
  checkFiniteRange("gap", gap, 0.0, MaxStyleNumber)
  row(@[
    column(@[sidebar], key = subKey(key, "sidebar"), variant = "secondary",
      styles = style({"width": $sidebarWidth, "height": "full",
        "px": "12", "py": "12", "gap": "8"})),
    column(children, key = subKey(key, "content"),
      styles = style({"width": "full", "height": "full",
        "px": $contentPx, "py": $contentPy, "gap": $gap}))],
    key = key, styles = style({"width": "full", "height": "full", "gap": "1"}))

proc appShell*(sidebar: UiDescription, content: UiDescription, key = "",
    sidebarWidth = 220.0, contentPx = 24.0, contentPy = 20.0,
    gap = 16.0): UiDescription =
  ## Managed-description overload supporting child components and virtual lists.
  hostShell(shellRoot(key), @[
    hostShell(shellSidebar(sidebarWidth, key), @[sidebar]),
    hostShell(shellContent(contentPx, contentPy, gap, key), @[content])])

proc appShell*(sidebar: UiDescription, children: seq[UiDescription], key = "",
    sidebarWidth = 220.0, contentPx = 24.0, contentPy = 20.0,
    gap = 16.0): UiDescription =
  hostShell(shellRoot(key), @[
    hostShell(shellSidebar(sidebarWidth, key), @[sidebar]),
    hostShell(shellContent(contentPx, contentPy, gap, key), children)])

proc appShell*(sidebar: Node, children: seq[UiDescription], key = "",
    sidebarWidth = 220.0, contentPx = 24.0, contentPy = 20.0,
    gap = 16.0): UiDescription =
  if sidebar == nil: fail("appShell requires a sidebar")
  appShell(host(sidebar), children, key = key, sidebarWidth = sidebarWidth,
    contentPx = contentPx, contentPy = contentPy, gap = gap)

proc sidebarLayout*(sidebar, content: Node, key = "", sidebarWidth = 220.0,
    contentPx = 24.0, contentPy = 20.0, gap = 16.0): Node =
  ## Alias of `appShell` for callers that prefer layout-oriented naming.
  appShell(sidebar, content, key = key, sidebarWidth = sidebarWidth,
    contentPx = contentPx, contentPy = contentPy, gap = gap)

proc sidebarLayout*(sidebar: Node, children: seq[Node], key = "",
    sidebarWidth = 220.0, contentPx = 24.0, contentPy = 20.0,
    gap = 16.0): Node =
  appShell(sidebar, children, key = key, sidebarWidth = sidebarWidth,
    contentPx = contentPx, contentPy = contentPy, gap = gap)

proc sidebarLayout*(sidebar: UiDescription, content: UiDescription, key = "",
    sidebarWidth = 220.0, contentPx = 24.0, contentPy = 20.0,
    gap = 16.0): UiDescription =
  appShell(sidebar, content, key = key, sidebarWidth = sidebarWidth,
    contentPx = contentPx, contentPy = contentPy, gap = gap)

proc sidebarLayout*(sidebar: UiDescription, children: seq[UiDescription],
    key = "", sidebarWidth = 220.0, contentPx = 24.0, contentPy = 20.0,
    gap = 16.0): UiDescription =
  appShell(sidebar, children, key = key, sidebarWidth = sidebarWidth,
    contentPx = contentPx, contentPy = contentPy, gap = gap)

proc sidebarLayout*(sidebar: Node, children: seq[UiDescription], key = "",
    sidebarWidth = 220.0, contentPx = 24.0, contentPy = 20.0,
    gap = 16.0): UiDescription =
  appShell(sidebar, children, key = key, sidebarWidth = sidebarWidth,
    contentPx = contentPx, contentPy = contentPy, gap = gap)

proc navItem*(label: string, onClick: Callback = nil, key = "",
    active = false, icon = ButtonIcon.none, badge = "",
    disabled = false): Node =
  ## Leading-aligned native navigation item. The real button keeps `key`,
  ## keyboard Tab order, Space/Enter activation and UIA Invoke.
  checkNonBlank("navItem label", label)
  let trigger = button(label,
    onClick = (if disabled: nil else: onClick), key = key, disabled = disabled,
    variant = "ghost", icon = icon, leading = true,
    styles = style({"width": "full", "height": "34"}))
  var items = @[trigger]
  if badge.len > 0:
    items.add(uiBadge(badge, UiVariant.secondary))
  let surfaceVariant = if active: "selected" else: "default"
  let px = if badge.len > 0: "4" else: "0"
  row(items, key = subKey(key, "surface"), variant = surfaceVariant,
    styles = style({"width": "full", "height": "34", "align": "center",
      "gap": "6", "px": px}))

proc navSectionHeader(title: string): Node =
  row(@[text(title, variant = "secondary", singleLine = true,
    styles = style({"width": "full", "height": "20"}))],
    styles = style({"width": "full", "px": "8", "py": "4"}))

proc navSection*(title = "", children: seq[Node] = @[], key = ""): Node =
  ## Grouped navigation section with an optional muted section heading.
  var items: seq[Node]
  if title.len > 0: items.add(navSectionHeader(title))
  for child in children:
    if child == nil: fail("navSection cannot contain a nil child")
    items.add(child)
  column(items, key = key, styles = style({"width": "full", "gap": "4"}))

proc navSection*(title = "", children: seq[UiDescription],
    key = ""): UiDescription =
  var items: seq[UiDescription]
  if title.len > 0: items.add(host(navSectionHeader(title)))
  for child in children: items.add(child)
  hostShell(column(@[], key = key,
    styles = style({"width": "full", "gap": "4"})), items)

proc pageHeader*(title: string, subtitle = "", actions: seq[Node] = @[],
    children: seq[Node] = @[], key = ""): Node =
  ## Desktop page header: title + optional muted subtitle on the left,
  ## optional trailing action controls on the right.
  checkNonBlank("pageHeader title", title)
  if actions.len > 0 and children.len > 0:
    fail("pageHeader accepts either actions or nested children, not both")
  var heading = @[uiTitle(title, key = subKey(key, "title"))]
  if subtitle.len > 0:
    heading.add(uiDesc(subtitle, key = subKey(key, "subtitle")))
  var rowItems = @[column(heading, styles = style({"width": "full", "gap": "4"}))]
  let trailing = if actions.len > 0: actions else: children
  if trailing.len > 0:
    for item in trailing:
      if item == nil: fail("pageHeader action cannot be nil")
    rowItems.add(row(trailing, key = subKey(key, "actions"),
      styles = style({"gap": "8", "align": "center"})))
  row(rowItems, key = key,
    styles = style({"width": "full", "align": "center", "gap": "12"}))

proc cardHeaderBlock(title, description: string, actions: seq[Node],
    key: string): Node =
  var parts: seq[Node]
  var textParts: seq[Node]
  if title.len > 0: textParts.add(uiTitle(title, key = subKey(key, "title")))
  if description.len > 0:
    textParts.add(uiDesc(description, key = subKey(key, "description")))
  if textParts.len > 0:
    parts.add(column(textParts, styles = style({"width": "full", "gap": "4"})))
  if actions.len > 0:
    for item in actions:
      if item == nil: fail("sectionCard action cannot be nil")
    parts.add(row(actions, key = subKey(key, "actions"),
      styles = style({"gap": "8", "align": "center"})))
  row(parts, key = subKey(key, "header"),
    styles = style({"width": "full", "align": "center", "gap": "12"}))

proc sectionCard*(title = "", description = "", children: seq[Node] = @[],
    actions: seq[Node] = @[], key = ""): Node =
  ## Elevated desktop surface card using asymmetric axial padding (px=20, py=16).
  var items: seq[Node]
  let hasHeader = title.len > 0 or description.len > 0 or actions.len > 0
  if hasHeader:
    items.add(cardHeaderBlock(title, description, actions, key))
  if children.len > 0:
    if hasHeader: items.add(uiRule())
    for child in children:
      if child == nil: fail("sectionCard cannot contain a nil child")
    items.add(column(children, key = subKey(key, "body"),
      styles = style({"width": "full", "gap": "10"})))
  core.ui(NodeKind.column, key = key, children = items,
    styles = style({"width": "full", "px": "20", "py": "16", "gap": "12"}),
    attributes = uiAttrs(UiRole.card))

proc sectionCard*(title = "", description = "", children: seq[UiDescription],
    actions: seq[Node] = @[], key = ""): UiDescription =
  var items: seq[UiDescription]
  let hasHeader = title.len > 0 or description.len > 0 or actions.len > 0
  if hasHeader:
    items.add(host(cardHeaderBlock(title, description, actions, key)))
  if children.len > 0:
    if hasHeader: items.add(host(uiRule()))
    items.add(hostShell(column(@[], key = subKey(key, "body"),
      styles = style({"width": "full", "gap": "10"})), children))
  hostShell(core.ui(NodeKind.column, key = key,
    styles = style({"width": "full", "px": "20", "py": "16", "gap": "12"}),
    attributes = uiAttrs(UiRole.card)), items)

proc settingRowLead(title, description, key: string): Node =
  var textParts = @[uiLabel(title, key = subKey(key, "title"))]
  if description.len > 0:
    textParts.add(uiFieldDesc(description, key = subKey(key, "description")))
  column(textParts, styles = style({"width": "full", "gap": "2"}))

proc settingRow*(title: string, description = "", control: Node = nil,
    children: seq[Node] = @[], key = ""): Node =
  ## Two-column desktop preference row: label + description on the left,
  ## interactive control(s) aligned on the right.
  checkNonBlank("settingRow title", title)
  if control != nil and children.len > 0:
    fail("settingRow accepts either control or nested children, not both")
  var items = @[settingRowLead(title, description, key)]
  if control != nil:
    items.add(row(@[control], key = subKey(key, "control"),
      styles = style({"gap": "8", "align": "center"})))
  elif children.len > 0:
    for child in children:
      if child == nil: fail("settingRow control cannot be nil")
    items.add(row(children, key = subKey(key, "control"),
      styles = style({"gap": "8", "align": "center"})))
  row(items, key = key,
    styles = style({"width": "full", "py": "8", "gap": "12", "align": "center"}))

proc settingRow*(title: string, description = "", children: seq[UiDescription],
    key = ""): UiDescription =
  checkNonBlank("settingRow title", title)
  var items = @[host(settingRowLead(title, description, key))]
  if children.len > 0:
    items.add(hostShell(row(@[], key = subKey(key, "control"),
      styles = style({"gap": "8", "align": "center"})), children))
  hostShell(row(@[], key = key,
    styles = style({"width": "full", "py": "8", "gap": "12",
      "align": "center"})), items)

proc listRow*(title: string, subtitle = "", meta = "", selected = false,
    onClick: Callback = nil, trailing: Node = nil, children: seq[Node] = @[],
    key = "", disabled = false): Node =
  ## Compact desktop list item. When `onClick` is supplied, the primary action
  ## stays a real native button for keyboard Tab/Space/Enter and UIA Invoke.
  checkNonBlank("listRow title", title)
  if trailing != nil and children.len > 0:
    fail("listRow accepts either trailing or nested children, not both")
  var leadParts: seq[Node]
  if onClick != nil:
    leadParts.add(button(title,
      onClick = (if disabled: nil else: onClick), key = key,
      disabled = disabled, variant = "ghost", leading = true,
      styles = style({"width": "full", "height": "32"})))
  else:
    leadParts.add(uiLabel(title, key = subKey(key, "title")))
  if subtitle.len > 0:
    leadParts.add(uiFieldDesc(subtitle, key = subKey(key, "subtitle")))
  var rowItems = @[column(leadParts, styles = style({"width": "full", "gap": "2"}))]
  if meta.len > 0:
    rowItems.add(core.ui(NodeKind.text, key = subKey(key, "meta"), text = meta,
      attributes = uiAttrs(UiRole.fieldDescription)))
  if trailing != nil:
    rowItems.add(trailing)
  elif children.len > 0:
    for child in children:
      if child == nil: fail("listRow trailing child cannot be nil")
    rowItems.add(row(children, key = subKey(key, "trailing"),
      styles = style({"gap": "8", "align": "center"})))
  let rowKey = if onClick != nil: subKey(key, "row") else: key
  let rowVariant = if selected: "selected" else: "default"
  row(rowItems, key = rowKey, variant = rowVariant,
    styles = style({"width": "full", "px": "12", "py": "8", "gap": "10",
      "align": "center"}))

proc emptyStateHeader(title, description, key: string): Node =
  var headerParts = @[core.ui(NodeKind.text, key = subKey(key, "title"),
    text = title, styles = style({"width": "full"}),
    attributes = uiAttrs(UiRole.emptyTitle))]
  if description.len > 0:
    headerParts.add(core.ui(NodeKind.text, key = subKey(key, "description"),
      text = description, styles = style({"width": "full"}),
      attributes = uiAttrs(UiRole.emptyDescription)))
  core.ui(NodeKind.column, children = headerParts,
    styles = style({"width": "full", "gap": "8", "align": "center"}),
    attributes = uiAttrs(UiRole.emptyHeader))

proc emptyState*(title: string, description = "", action: Node = nil,
    children: seq[Node] = @[], key = ""): Node =
  ## Centered empty state built directly on standard `UiRole.empty*` primitives.
  checkNonBlank("emptyState title", title)
  if action != nil and children.len > 0:
    fail("emptyState accepts either action or nested children, not both")
  var parts = @[emptyStateHeader(title, description, key)]
  let actionItems = if action != nil: @[action] else: children
  if actionItems.len > 0:
    for item in actionItems:
      if item == nil: fail("emptyState action cannot be nil")
    parts.add(core.ui(NodeKind.column, children = actionItems,
      styles = style({"width": "full", "gap": "16", "align": "center"}),
      attributes = uiAttrs(UiRole.emptyContent)))
  core.ui(NodeKind.column, key = key, children = parts,
    styles = style({"width": "full", "padding": "24", "gap": "24",
      "align": "center", "justify": "center"}),
    attributes = uiAttrs(UiRole.empty))

proc emptyState*(title: string, description = "", children: seq[UiDescription],
    key = ""): UiDescription =
  checkNonBlank("emptyState title", title)
  var parts = @[host(emptyStateHeader(title, description, key))]
  if children.len > 0:
    parts.add(hostShell(core.ui(NodeKind.column,
      styles = style({"width": "full", "gap": "16", "align": "center"}),
      attributes = uiAttrs(UiRole.emptyContent)), children))
  hostShell(core.ui(NodeKind.column, key = key,
    styles = style({"width": "full", "padding": "24", "gap": "24",
      "align": "center", "justify": "center"}),
    attributes = uiAttrs(UiRole.empty)), parts)
