## Typed Nim constructors for native controls and layout descriptions.
import std/[math, tables]
import ./core
import ./graphics
from ./styles import ButtonIcon
export core except keyStorageBytesInternal, itemIndexInternal, stageRowsInternal
export ButtonIcon

proc canvasNodeInternal*(frame: CanvasFrame, key = "", styles: Styles = default(Styles)): Node =
  ui(NodeKind.canvasHost, key = key, styles = styles, canvas = some(frame))

proc column*(children: seq[Node], key = "", styles: Styles = default(Styles), variant = "default"): Node =
  ui(NodeKind.column, key = key, children = children, styles = styles,
    attributes = (if variant == "default": default(Styles) else: style({"variant": variant})))
proc row*(children: seq[Node], key = "", styles: Styles = default(Styles), variant = "default"): Node =
  ui(NodeKind.row, key = key, children = children, styles = styles,
    attributes = (if variant == "default": default(Styles) else: style({"variant": variant})))
proc text*(value: string, key = "", styles: Styles = default(Styles),
           variant = "default", singleLine = false): Node =
  var attrs = if variant == "default": default(Styles) else: style({"variant": variant})
  if singleLine: attrs["single_line"] = "true"
  ui(NodeKind.text, key = key, text = value, styles = styles, attributes = attrs)
proc button*(label: string, onClick: Callback = nil, key = "", disabled = false,
             styles: Styles = default(Styles), variant = "primary",
             icon = ButtonIcon.none, leading = false): Node =
  ## Optional visual hint, never part of the accessible button name.
  ## Unsupported backends keep the native text button.
  var attrs = style({"variant": variant})
  if icon != ButtonIcon.none: attrs["button_icon"] = $icon
  if leading: attrs["button_leading"] = "true"
  ui(NodeKind.button, key = key, text = label, onClick = onClick,
     disabled = disabled, styles = styles, attributes = attrs)
proc input*(value: string, onChange: Callback = nil, key = "", placeholder = "",
            onSubmit: Callback = nil, disabled = false,
            styles: Styles = default(Styles), resetToken: uint64 = 0, variant = "default",
            multiline = false): Node =
  ## Multiline uses native wrapping/scrolling and Enter inserts a newline.
  ## Keep this mode stable for a given key; use a new key to change it.
  var attributes = default(Styles)
  if multiline: attributes["multiline"] = "true"
  if variant != "default": attributes["variant"] = variant
  if resetToken != 0:
    attributes["input_reset_token"] = $resetToken
  ui(NodeKind.input, key = key, text = value, placeholder = placeholder,
    onChange = onChange, onSubmit = onSubmit, disabled = disabled, styles = styles,
    attributes = attributes)
proc checkbox*(label: string, checked: bool, onChange: Callback = nil, key = "",
               disabled = false, styles: Styles = default(Styles)): Node =
  ui(NodeKind.checkbox, key = key, text = label, onChange = onChange,
    disabled = disabled, styles = styles, attributes = style({"checked": $checked}))
proc switch*(label: string, checked: bool, onChange: Callback = nil, key = "",
             disabled = false, styles: Styles = default(Styles)): Node =
  ui(NodeKind.toggle, key = key, text = label, onChange = onChange,
    disabled = disabled, styles = styles, attributes = style({"checked": $checked}))
proc progress*(value: float64, key = "", styles: Styles = default(Styles)): Node =
  if classify(value) in {fcNan, fcInf, fcNegInf}: fail("invalid progress value")
  ui(NodeKind.progress, key = key, styles = styles,
    attributes = style({"value": $clamp(value, 0.0, 100.0)}))
proc tag*(label: string, key = "", variant = "primary",
          styles: Styles = default(Styles)): Node =
  ui(NodeKind.tag, key = key, text = label, styles = styles,
    attributes = style({"variant": variant}))
proc separator*(key = "", styles: Styles = default(Styles)): Node =
  ui(NodeKind.separator, key = key, styles = styles)
proc spacer*(key = "", flex = 1.0, styles: Styles = default(Styles)): Node =
  ## Adaptive flex spacer along the enclosing row or column's main axis.
  if classify(flex) in {fcNan, fcInf, fcNegInf} or flex < 0.0 or flex > 1_000_000.0:
    fail("spacer flex must be finite and in 0..1000000")
  var layout = styles
  if "flex_grow" notin layout:
    layout["flex_grow"] = $flex
  ui(NodeKind.column, key = key, styles = layout)
proc spinner*(key = "", styles: Styles = default(Styles)): Node =
  ui(NodeKind.spinner, key = key, styles = styles)
