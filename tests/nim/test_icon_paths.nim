## Frozen icon ordinals, the platform-neutral 16x16 geometry source, and the
## strict Win32 capability path for the desktop glyph set. Runs on Linux: no
## Win32, GDI+ or HWND is touched.
import std/[unittest, options, math, tables]
import leaf/[core, styles, backend, native_theme]
import leaf/widgets
import leaf/backends/win32/capabilities
import leaf/ui as standard
import leaf/ui/icon_paths
from leaf/ui/icons import icon

proc widgetButton(label: string, glyph: ButtonIcon): Node =
  ## The legacy widget button, reached through a local wrapper: the NodeKind
  ## field named button shadows the proc at some call sites.
  button(label, icon = glyph)

proc finite(value: float32): bool =
  classify(value) notin {fcNan, fcInf, fcNegInf}

proc insideViewbox(value: float32): bool =
  ## Every coordinate, radius and extent lives strictly inside the 16x16 grid
  ## the renderers scale from.
  finite(value) and value > 0.0'f32 and value < 16.0'f32

suite "platform-neutral icon geometry":
  test "the original thirteen ordinals stay frozen":
    check ord(ButtonIcon.none) == 0
    check ord(ButtonIcon.notebook) == 1
    check ord(ButtonIcon.star) == 2
    check ord(ButtonIcon.archive) == 3
    check ord(ButtonIcon.plus) == 4
    check ord(ButtonIcon.dot) == 5
    check ord(ButtonIcon.restore) == 6
    check ord(ButtonIcon.close) == 7
    check ord(ButtonIcon.person) == 8
    check ord(ButtonIcon.minus) == 9
    check ord(ButtonIcon.chevronDown) == 10
    check ord(ButtonIcon.info) == 11
    check ord(ButtonIcon.chevronRight) == 12
    # Appended desktop glyphs extend the enum without renumbering anything.
    check ord(ButtonIcon.search) == 13
    check ord(ButtonIcon.externalLink) == 50
    check ord(ButtonIcon.leaf) == 51

  test "none is empty and every other glyph has valid in-viewbox geometry":
    check iconPrimitives(ButtonIcon.none).len == 0
    var described = 0
    for icon in ButtonIcon.low .. ButtonIcon.high:
      let primitives = iconPrimitives(icon)
      if icon == ButtonIcon.none:
        check primitives.len == 0
        continue
      inc described
      check primitives.len > 0
      for primitive in primitives:
        case primitive.kind
        of ipPolyline:
          check primitive.points.len >= 2
        of ipPolygon:
          check primitive.points.len >= 3
        of ipCircle:
          check finite(primitive.r) and primitive.r > 0.0'f32
          check insideViewbox(primitive.r)
          check insideViewbox(primitive.cx) and insideViewbox(primitive.cy)
          check primitive.cx - primitive.r > 0.0'f32
          check primitive.cx + primitive.r < 16.0'f32
          check primitive.cy - primitive.r > 0.0'f32
          check primitive.cy + primitive.r < 16.0'f32
        of ipRect:
          check finite(primitive.w) and finite(primitive.h)
          check primitive.w > 0.0'f32 and primitive.h > 0.0'f32
          check insideViewbox(primitive.x) and insideViewbox(primitive.y)
          check insideViewbox(primitive.w) and insideViewbox(primitive.h)
          check finite(primitive.rx) and primitive.rx >= 0.0'f32
          check primitive.rx < 16.0'f32
          check primitive.x + primitive.w < 16.0'f32
          check primitive.y + primitive.h < 16.0'f32
        for point in primitive.points:
          check finite(point.x) and finite(point.y)
          check insideViewbox(point.x) and insideViewbox(point.y)
    check described == ord(ButtonIcon.high)

  test "desktop glyphs satisfy the strict native capability contract":
    for glyph in [ButtonIcon.search, ButtonIcon.settings, ButtonIcon.sun,
        ButtonIcon.moon, ButtonIcon.checkCircle, ButtonIcon.sidebar, ButtonIcon.leaf]:
      let glyphNode = icon(glyph, "图标")
      let glyphProps = normalizeProps(glyphNode)
      check glyphProps.standardUi.isSome
      check glyphProps.standardUi.get.role == UiRole.galleryIcon
      check glyphProps.control.buttonIcon == glyph
      check checkTypedCapabilities(glyphNode.key, glyphNode.kind, glyphProps,
        win32Capabilities(leafLight), strict).len == 0
      let pushButton = widgetButton("操作", glyph)
      let buttonProps = normalizeProps(pushButton)
      check buttonProps.control.buttonIcon == glyph
      check buttonProps.control.variant == some(variantPrimary)
      check checkTypedCapabilities(pushButton.key, pushButton.kind,
        buttonProps, win32Capabilities(leafLight), strict).len == 0
      # A standard button keeps its typed role and its required vector: the
      # modern families declare that capability, the classic system theme cannot.
      # Same attribute vocabulary the standard facade emits, plus the glyph.
      var standardAttributes = style({"ui_role": "button",
        "ui_variant": "default", "ui_size": "normal", "ui_invalid": "false",
        "ui_loading": "false"})
      standardAttributes["button_icon"] = $glyph
      let standardButton = ui(NodeKind.button, key="vector", text="操作",
        styles=style({"height": "36"}), attributes=standardAttributes)
      let standardProps = normalizeProps(standardButton)
      check standardProps.standardUi.get.role == UiRole.button
      check standardProps.control.buttonIcon == glyph
      check checkTypedCapabilities(standardButton.key, standardButton.kind,
        standardProps, win32Capabilities(leafLight), strict).len == 0
      expect UiError:
        discard checkTypedCapabilities(standardButton.key, standardButton.kind,
          standardProps, win32Capabilities(systemTheme), strict)

  test "a glyph-free standard button needs no vector capability":
    check checkTypedCapabilities("plain", NodeKind.button,
      normalizeProps(standard.button("操作")), win32Capabilities(leafLight),
      strict).len == 0
    # The classic system theme declares no standard roles at all: the facade is
    # refused rather than approximated, whether or not a glyph is requested.
    expect UiError:
      discard checkTypedCapabilities("plain", NodeKind.button,
        normalizeProps(standard.button("操作")), win32Capabilities(systemTheme),
        compatible)

  test "the classic system theme still refuses a required vector glyph":
    for glyph in [ButtonIcon.search, ButtonIcon.checkCircle, ButtonIcon.sidebar, ButtonIcon.leaf]:
      let node = icon(glyph, "图标")
      expect UiError:
        discard checkTypedCapabilities(node.key, node.kind, normalizeProps(node),
          win32Capabilities(systemTheme), strict)
      expect UiError:
        discard checkTypedCapabilities(node.key, node.kind, normalizeProps(node),
          win32Capabilities(systemTheme), compatible)
