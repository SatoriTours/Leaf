## Pure semantic paint resolution; native painters never choose their own colors.
import ../ui_contract
import ../native_theme
import ./[tokens, gallery_tokens]


type UiPaintColors* = object
  fill*, border*, text*, ring*: uint32

proc withAlpha(color: SrgbColor, alpha: float64): SrgbColor =
  srgb(color.r, color.g, color.b, color.a * alpha)

proc buttonAppearanceImpl(mode: UiColorMode, variant: UiVariant,
    surface: SrgbColor, hot, disabled, gallery: bool): UiPaintColors =
  let p = if gallery: galleryPalette(mode) else: neutralPalette(mode)
  if gallery:
    let base = rgb24(surface)
    let soft = rgb24(p[UiColorToken.secondary])
    let fill = if disabled and variant notin {UiVariant.ghost,UiVariant.link}: soft
      else:
        case variant
        of UiVariant.default:
          rgb24(if hot: composite(withAlpha(p[UiColorToken.primary],0.9),surface) else: p[UiColorToken.primary])
        of UiVariant.destructive: rgb24(p[UiColorToken.destructive])
        of UiVariant.outline: (if hot: soft else: rgb24(p[UiColorToken.card]))
        of UiVariant.secondary: soft
        of UiVariant.ghost: (if hot: soft else: base)
        of UiVariant.link: base
    let border = if variant == UiVariant.outline: rgb24(p[UiColorToken.input]) else: fill
    let text = p[if disabled: UiColorToken.mutedForeground
      elif variant in {UiVariant.default,UiVariant.destructive}: UiColorToken.primaryForeground
      elif variant == UiVariant.link: UiColorToken.accentForeground else: UiColorToken.foreground]
    return UiPaintColors(fill:fill,border:border,text:rgb24(text),ring:rgb24(p[UiColorToken.ring]))
  var fill = p[UiColorToken.primary]
  var text = p[UiColorToken.primaryForeground]
  var border: SrgbColor
  case variant
  of UiVariant.default:
    if hot: fill = composite(withAlpha(fill, 0.9), surface)
    border = fill
  of UiVariant.destructive:
    fill = p[UiColorToken.destructive]
    text = srgb(1, 1, 1)
    if mode == UiColorMode.dark: fill = composite(withAlpha(fill, 0.6), surface)
    elif hot: fill = composite(withAlpha(fill, 0.9), surface)
    border = fill
  of UiVariant.outline:
    fill = if hot: p[UiColorToken.accent] else: surface
    if mode == UiColorMode.dark and not hot:
      fill = composite(withAlpha(p[UiColorToken.input], 0.3), surface)
    border = composite(p[if mode == UiColorMode.dark: UiColorToken.input else: UiColorToken.border], fill)
    text = p[UiColorToken.foreground]
  of UiVariant.secondary:
    fill = p[UiColorToken.secondary]
    if hot: fill = composite(withAlpha(fill, 0.8), surface)
    border = fill
    text = p[UiColorToken.secondaryForeground]
  of UiVariant.ghost, UiVariant.link:
    fill = if hot and variant == UiVariant.ghost:
        composite(withAlpha(p[UiColorToken.accent], if mode == UiColorMode.dark: 0.5 else: 1.0), surface)
      else: surface
    border = fill
    text = p[if variant == UiVariant.link: UiColorToken.primary else: UiColorToken.foreground]
  if disabled:
    fill = composite(withAlpha(fill, 0.5), surface)
    border = composite(withAlpha(border, 0.5), surface)
    text = composite(withAlpha(text, 0.5), surface)
  UiPaintColors(fill:rgb24(fill), border:rgb24(border), text:rgb24(text),
    ring:rgb24(composite(withAlpha(p[UiColorToken.ring],0.5),surface)))

proc buttonAppearance*(mode: UiColorMode, variant: UiVariant,
    surface: SrgbColor, hot = false, disabled = false): UiPaintColors =
  ## Frozen shadcn/shadcn-like entry point: exactly the five-argument shape
  ## every existing caller and proc-typed variable was written against.
  buttonAppearanceImpl(mode, variant, surface, hot, disabled, gallery = false)

proc buttonAppearance*(mode: UiColorMode, variant: UiVariant,
    surface: SrgbColor, hot = false, disabled = false,
    gallery: bool): UiPaintColors =
  ## Gallery-aware overload. `gallery` is required so the historical
  ## five-argument call keeps meaning "not gallery" instead of silently
  ## binding the fifth boolean to the wrong parameter.
  buttonAppearanceImpl(mode, variant, surface, hot, disabled, gallery)

type UiCheckColors* = object
  fill*, border*, mark*, text*, ring*: uint32

proc checkAppearanceImpl(mode: UiColorMode, role: UiRole, surface: SrgbColor,
    checked, disabled, invalid, gallery: bool): UiCheckColors =
  if role notin {UiRole.checkbox,UiRole.switch,UiRole.radioGroupItem} or
      (invalid and role!=UiRole.checkbox):
    raise newException(ValueError,"unsupported check appearance")
  let p=if gallery: galleryPalette(mode) else: neutralPalette(mode)
  if gallery:
    let fill = p[if disabled or (role==UiRole.switch and not checked): UiColorToken.secondary
      elif checked: UiColorToken.primary else: UiColorToken.card]
    let border = p[if invalid: UiColorToken.destructive
      elif checked and not disabled: UiColorToken.primary else: UiColorToken.input]
    let mark = p[if checked and not disabled: UiColorToken.primaryForeground
      elif role==UiRole.switch: UiColorToken.card else: UiColorToken.mutedForeground]
    let ring=p[if invalid:UiColorToken.destructive else:UiColorToken.ring]
    let text=p[if disabled:UiColorToken.mutedForeground else:UiColorToken.foreground]
    return UiCheckColors(fill:rgb24(fill),border:rgb24(border),mark:rgb24(mark),text:rgb24(text),ring:rgb24(ring))
  var fill=surface
  var border,mark: SrgbColor
  if role==UiRole.radioGroupItem:
    # Neutral radio: the ring carries the state, the inner dot is the mark.
    # An unchecked radio keeps the input border, a checked one turns primary.
    if mode==UiColorMode.dark: fill=composite(withAlpha(p[UiColorToken.input],0.3),surface)
    border=if checked:p[UiColorToken.primary] else:composite(p[UiColorToken.input],fill)
    mark=p[UiColorToken.primary]
  elif role==UiRole.checkbox:
    if mode==UiColorMode.dark: fill=composite(withAlpha(p[UiColorToken.input],0.3),surface)
    if checked: fill=p[UiColorToken.primary]
    border=if checked:p[UiColorToken.primary] else:composite(p[UiColorToken.input],fill)
    mark=p[UiColorToken.primaryForeground]
    if invalid: border=p[UiColorToken.destructive]
  else:
    fill=if checked:p[UiColorToken.primary]
      else:composite(withAlpha(p[UiColorToken.input],if mode==UiColorMode.dark:0.8 else:1.0),surface)
    border=fill # upstream transparent border, same track face
    mark=if mode==UiColorMode.dark:
        p[if checked:UiColorToken.primaryForeground else:UiColorToken.foreground]
      else:p[UiColorToken.background]
  var text=p[UiColorToken.foreground]
  if disabled:
    fill=composite(withAlpha(fill,0.5),surface)
    border=composite(withAlpha(border,0.5),surface)
    mark=composite(withAlpha(mark,0.5),surface)
    text=composite(withAlpha(text,0.5),surface)
  let ring=p[if invalid:UiColorToken.destructive else:UiColorToken.ring]
  UiCheckColors(fill:rgb24(fill),border:rgb24(border),mark:rgb24(mark),text:rgb24(text),
    ring:rgb24(composite(withAlpha(ring,if invalid:(if mode==UiColorMode.dark:0.4 else:0.2) else:0.5),surface)))

proc checkAppearance*(mode: UiColorMode, role: UiRole, surface: SrgbColor,
    checked = false, disabled = false, invalid = false): UiCheckColors =
  ## Frozen six-argument entry point, kept byte-for-byte compatible.
  checkAppearanceImpl(mode, role, surface, checked, disabled, invalid,
    gallery = false)

proc checkAppearance*(mode: UiColorMode, role: UiRole, surface: SrgbColor,
    checked = false, disabled = false, invalid = false,
    gallery: bool): UiCheckColors =
  ## Gallery-aware overload; `gallery` is required for the same reason as
  ## the button overload above.
  checkAppearanceImpl(mode, role, surface, checked, disabled, invalid, gallery)

proc badgeAppearance*(mode: UiColorMode, variant: UiVariant,
    surface: SrgbColor, gallery: bool): UiPaintColors =
  ## Span badge has neither hover nor button-specific dark outline input fill.
  let p=if gallery:galleryPalette(mode) else:neutralPalette(mode)
  var fill=surface
  var ink=p[UiColorToken.foreground]
  case variant
  of UiVariant.default:
    fill=p[UiColorToken.primary];ink=p[UiColorToken.primaryForeground]
  of UiVariant.secondary:
    fill=p[UiColorToken.secondary];ink=p[UiColorToken.secondaryForeground]
  of UiVariant.destructive:
    fill=p[UiColorToken.destructive];ink=srgb(1,1,1)
    if mode==UiColorMode.dark and not gallery:fill=composite(withAlpha(fill,0.6),surface)
  of UiVariant.link:ink=p[UiColorToken.primary]
  else:discard
  let border=if variant==UiVariant.outline:composite(p[UiColorToken.border],surface) else:fill
  UiPaintColors(fill:rgb24(fill),border:rgb24(border),text:rgb24(ink))

proc badgeAppearance*(mode: UiColorMode, variant: UiVariant,
    surface: SrgbColor): UiPaintColors =
  badgeAppearance(mode,variant,surface,gallery=false)


# --- Unified theme overloads -------------------------------------------------
# The (mode, ..., gallery) entry points above stay frozen for the two original
# skinned families. These take the resolved theme instead, so one painter serves
# every modern family and still delegates to the exact shadcn/gallery maths.

proc opaque(color: SrgbColor): SrgbColor = srgb(color.r, color.g, color.b)

proc blendTo(base, ink: SrgbColor, weight: float64): SrgbColor =
  ## Convex mix; both inputs are already opaque so no alpha is invented.
  srgb(base.r + (ink.r - base.r) * weight,
    base.g + (ink.g - base.g) * weight,
    base.b + (ink.b - base.b) * weight)

proc semanticRing(theme: NativeTheme, surface: SrgbColor, invalid: bool): uint32 =
  ## Focus/halo colour from the theme's own ring token and focus alpha.
  let p = theme.uiPalette
  let base = opaque(p[if invalid: UiColorToken.destructive else: UiColorToken.ring])
  let alpha = theme.semanticStatus.focusRingAlpha +
    (if invalid and not theme.isPinePaper: 0.12 else: 0.0)
  rgb24(composite(srgb(base.r, base.g, base.b, alpha), surface))

proc buttonAppearance*(theme: NativeTheme, variant: UiVariant,
    surface: SrgbColor, hot, disabled, pressed: bool): UiPaintColors =
  ## Theme-driven paint colours. shadcn and gallery keep their exact former
  ## maths; every other modern family resolves from its own two sources.
  let active = hot or pressed
  if theme.isPinePaper and variant in {UiVariant.default, UiVariant.outline, UiVariant.ghost}:
    let face = if variant == UiVariant.ghost:
        ghostButtonColors(theme, rgb24(surface), hot=hot, disabled=disabled, pressed=pressed)
      else:
        buttonColors(theme, primary=variant == UiVariant.default, hot=hot, pressed=pressed, disabled=disabled)
    return UiPaintColors(fill: face.fill, border: face.border, text: face.text,
      ring: semanticRing(theme, surface, invalid = false))
  if theme.isShadcn:
    return buttonAppearance(theme.uiMode, variant, surface, active, disabled,
      gallery = false)
  if theme.isGallery:
    return buttonAppearance(theme.uiMode, variant, surface, active, disabled,
      gallery = true)
  if not theme.hasRuntimeUiTheme:
    raise newException(ValueError, "system theme has no button appearance")
  let p = theme.uiPalette
  var fill = p[UiColorToken.primary]
  var text = p[UiColorToken.primaryForeground]
  var border = fill
  case variant
  of UiVariant.default:
    # The semantic hover token is the accepted primary hover face.
    if active: fill = hexSrgb(theme.semanticStatus.accentHover)
    border = fill
  of UiVariant.destructive:
    fill = p[UiColorToken.destructive]
    text = srgb(1, 1, 1)
    if theme.isPinePaper:
      text = p[UiColorToken.primaryForeground]
      if active:
        fill = blendTo(fill, opaque(p[UiColorToken.foreground]), if pressed: 0.25 else: 0.12)
    elif active: fill = composite(withAlpha(fill, 0.9), surface)
    border = fill
  of UiVariant.outline:
    fill = (if active: p[UiColorToken.accent] else: p[UiColorToken.card])
    border = opaque(p[UiColorToken.input])
    text = p[UiColorToken.foreground]
  of UiVariant.secondary:
    fill = p[UiColorToken.secondary]
    if active:
      fill = blendTo(fill, opaque(p[UiColorToken.foreground]),
        if pressed and theme.isPinePaper: 0.15 else: 0.08)
    border = fill
    text = p[UiColorToken.secondaryForeground]
  of UiVariant.ghost:
    fill = (if active: p[UiColorToken.accent] else: surface)
    border = fill
    text = p[UiColorToken.foreground]
  of UiVariant.link:
    fill = surface
    border = surface
    text = p[UiColorToken.primary]
    if theme.isPinePaper and active:
      text = hexSrgb(buttonColors(theme, primary=true, hot=hot, pressed=pressed).fill)
  if disabled:
    # Clear, low-contrast, never blurred: a muted face with readable ink.
    let soft = p[UiColorToken.muted]
    fill = (if variant in {UiVariant.ghost, UiVariant.link}: surface else: soft)
    border = (if variant == UiVariant.outline:
        composite(p[UiColorToken.border], soft)
      else: fill)
    text = composite(p[UiColorToken.mutedForeground], soft)
  UiPaintColors(fill: rgb24(fill), border: rgb24(border), text: rgb24(text),
    ring: semanticRing(theme, surface, invalid = false))

proc buttonAppearance*(theme: NativeTheme, variant: UiVariant,
    surface: SrgbColor, hot = false, disabled = false): UiPaintColors =
  buttonAppearance(theme, variant, surface, hot, disabled, pressed = false)

proc toggleAppearance*(theme: NativeTheme, surface: SrgbColor, selected: bool,
    hot = false, disabled = false, pressed = false): UiPaintColors =
  result = buttonAppearance(theme, UiVariant.outline, surface, hot, disabled, pressed)
  if selected and not disabled:
    let p = theme.uiPalette
    let selectedSurface = rgb24(p[UiColorToken.accent])
    result.fill = if theme.isPinePaper:
        ghostButtonColors(theme, selectedSurface, hot=hot, pressed=pressed).fill
      else: selectedSurface
    result.border = if theme.isPinePaper: result.fill else: rgb24(p[UiColorToken.primary])
    result.text = rgb24(p[UiColorToken.accentForeground])

proc checkAppearance*(theme: NativeTheme, role: UiRole, surface: SrgbColor,
    checked = false, disabled = false, invalid = false): UiCheckColors =
  ## Theme-driven check/radio/switch paint. shadcn and gallery delegate.
  if role notin {UiRole.checkbox, UiRole.switch, UiRole.radioGroupItem} or
      (invalid and role != UiRole.checkbox):
    raise newException(ValueError, "unsupported check appearance")
  if theme.isShadcn:
    return checkAppearance(theme.uiMode, role, surface, checked, disabled,
      invalid, gallery = false)
  if theme.isGallery:
    return checkAppearance(theme.uiMode, role, surface, checked, disabled,
      invalid, gallery = true)
  if not theme.hasRuntimeUiTheme:
    raise newException(ValueError, "system theme has no check appearance")
  let p = theme.uiPalette
  let card = p[UiColorToken.card]
  let line = opaque(p[UiColorToken.input])
  var fill = card
  var border = line
  var mark = p[UiColorToken.primaryForeground]
  case role
  of UiRole.checkbox:
    if checked:
      fill = p[UiColorToken.primary]
      border = p[UiColorToken.primary]
    if invalid: border = p[UiColorToken.destructive]
  of UiRole.radioGroupItem:
    # The ring carries the state; the inner dot is the mark.
    border = if checked: p[UiColorToken.primary] else: line
    mark = p[UiColorToken.primary]
  of UiRole.switch:
    fill = if checked: p[UiColorToken.primary] else: line
    border = fill
    mark = p[if checked: UiColorToken.primaryForeground
      else: UiColorToken.card]
  else: discard
  var text = p[UiColorToken.foreground]
  if disabled:
    let soft = p[UiColorToken.muted]
    fill = (if role == UiRole.radioGroupItem: surface else: soft)
    border = composite(p[UiColorToken.border], soft)
    mark = composite(p[UiColorToken.mutedForeground], soft)
    text = composite(p[UiColorToken.mutedForeground], soft)
  UiCheckColors(fill: rgb24(fill), border: rgb24(border), mark: rgb24(mark),
    text: rgb24(text), ring: semanticRing(theme, surface, invalid))

proc badgeAppearance*(theme: NativeTheme, variant: UiVariant,
    surface: SrgbColor): UiPaintColors =
  ## Theme-driven badge paint; shadcn and gallery delegate to their own maths.
  if theme.isShadcn:
    return badgeAppearance(theme.uiMode, variant, surface, gallery = false)
  if theme.isGallery:
    return badgeAppearance(theme.uiMode, variant, surface, gallery = true)
  if not theme.hasRuntimeUiTheme:
    raise newException(ValueError, "system theme has no badge appearance")
  let p = theme.uiPalette
  var fill = surface
  var ink = p[UiColorToken.foreground]
  case variant
  of UiVariant.default:
    fill = p[UiColorToken.primary]
    ink = p[UiColorToken.primaryForeground]
  of UiVariant.secondary:
    fill = p[UiColorToken.secondary]
    ink = p[UiColorToken.secondaryForeground]
  of UiVariant.destructive:
    fill = p[UiColorToken.destructive]
    ink = if theme.isPinePaper: p[UiColorToken.primaryForeground] else: srgb(1, 1, 1)
  of UiVariant.link:
    ink = p[UiColorToken.primary]
  else: discard
  let border = if variant == UiVariant.outline:
      rgb24(composite(p[UiColorToken.border], surface))
    else: rgb24(fill)
  UiPaintColors(fill: rgb24(fill), border: border, text: rgb24(ink))
