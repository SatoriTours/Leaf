## Native appearance. Desktop applications default to shadcnLight.
## Tokens are logical RGB/DIP, never OS resources.
import ./ui/[tokens, gallery_tokens, presets]
export presets

type
  NativeTheme* = enum systemTheme, matsuLight, matsuDark, shadcnLight, shadcnDark,
    workbenchLight, workbenchDark, galleryLight, galleryDark,
    leafLight, leafDark, inkLight, inkDark, neutralLight, neutralDark,
    cobaltLight, cobaltDark
    ## Earlier ordinals stay frozen (wire/persisted compatibility); the eight
    ## modern presets are appended.
  ThemeMode* {.pure.} = enum system, light, dark
  SurfacePreset* {.pure.} = enum warm, neutral, cool
  AccentPreset* {.pure.} = enum pine, ink, blue
  ThemePreset* {.pure.} = enum
    ## The only shape a user can choose. Every member names one concrete
    ## (surface, accent) pair, so no configuration can ask for a combination
    ## the resolver would have to ignore.
    pinePaper, graphite, neutral, cobalt
  ThemeDensity* {.pure.} = enum compact, comfortable, spacious
  ThemeFamily* {.pure.} = enum familySystem, familyMatsu, familyShadcn,
    familyWorkbench, familyGallery, familyLeaf, familyInk, familyNeutral,
    familyCobalt
    ## A family owns exactly one light and one dark member, so a window-local
    ## color-mode switch never leaves the accepted skin family.
  ThemeSpec* = object
    ## Fully orthogonal and fully honoured: every field is consumed by
    ## `resolveNativeTheme`. The surface/accent pair is no longer a separate
    ## input that could contradict the resolved palette; it is derived from
    ## `preset` and readable through `surface()` / `accent()`.
    preset*: ThemePreset
    mode*: ThemeMode
    density*: ThemeDensity
  NativePalette* = object
    canvas*, surface*, panel*, ink*, muted*, line*, controlLine*: uint32
    accent*, accentHover*, accentSoft*, onAccent*, danger*: uint32
  NativeButtonColors* = object
    fill*, border*, text*: uint32

const
  NativeButtonWidth* = 96.0
  NativeButtonHeight* = 32.0
  NativeButtonRadius* = 5.0
  PineControlRadius* = 8
  NativeButtonInset* = 8.0
  NativeButtonIconSize* = 16.0
  NativeButtonIconGap* = 8.0
  NativeInputHeight* = 40.0
  NativeActionGap* = 8.0

proc themeEnabled*(theme: NativeTheme, highContrast: bool): bool =
  theme != systemTheme and not highContrast

proc isShadcn*(theme: NativeTheme): bool = theme in {shadcnLight, shadcnDark}
proc isPinePaper*(theme: NativeTheme): bool = theme in {leafLight, leafDark}
proc isWorkbench*(theme: NativeTheme): bool = theme in {workbenchLight, workbenchDark}
proc isGallery*(theme: NativeTheme): bool = theme in {galleryLight, galleryDark}
proc isUnifiedTheme*(theme: NativeTheme): bool =
  ## The eight preset-driven themes of the unified engine.
  theme in {leafLight..cobaltDark}
proc isModernUiTheme*(theme: NativeTheme): bool = theme != systemTheme
proc hasRuntimeUiTheme*(theme: NativeTheme): bool = theme != systemTheme
proc isDarkTheme*(theme: NativeTheme): bool =
  theme in {matsuDark, shadcnDark, workbenchDark, galleryDark,
    leafDark, inkDark, neutralDark, cobaltDark}
proc uiMode*(theme: NativeTheme): UiColorMode =
  if theme.isDarkTheme: UiColorMode.dark else: UiColorMode.light

proc themeFamily*(theme: NativeTheme): ThemeFamily =
  case theme
  of systemTheme: familySystem
  of matsuLight, matsuDark: familyMatsu
  of shadcnLight, shadcnDark: familyShadcn
  of workbenchLight, workbenchDark: familyWorkbench
  of galleryLight, galleryDark: familyGallery
  of leafLight, leafDark: familyLeaf
  of inkLight, inkDark: familyInk
  of neutralLight, neutralDark: familyNeutral
  of cobaltLight, cobaltDark: familyCobalt

proc sameThemeFamily*(a, b: NativeTheme): bool =
  ## Two windows may keep the accepted family across an in-window mode switch;
  ## a different family needs a rebuilt skin.
  themeFamily(a) == themeFamily(b)

proc surface*(preset: ThemePreset): SurfacePreset =
  ## Read-only metadata: the surface a preset really paints.
  case preset
  of ThemePreset.pinePaper: SurfacePreset.warm
  of ThemePreset.graphite: SurfacePreset.warm
  of ThemePreset.neutral: SurfacePreset.neutral
  of ThemePreset.cobalt: SurfacePreset.cool

proc accent*(preset: ThemePreset): AccentPreset =
  ## Read-only metadata: the accent a preset really paints.
  case preset
  of ThemePreset.pinePaper: AccentPreset.pine
  of ThemePreset.graphite: AccentPreset.ink
  of ThemePreset.neutral: AccentPreset.ink
  of ThemePreset.cobalt: AccentPreset.blue

proc surface*(spec: ThemeSpec): SurfacePreset = surface(spec.preset)
proc accent*(spec: ThemeSpec): AccentPreset = accent(spec.preset)

proc defaultTheme*(): ThemeSpec =
  ## Preserve the explicit ThemeSpec preset. Application defaults are set in core.
  ThemeSpec(preset: ThemePreset.pinePaper, mode: ThemeMode.light,
    density: ThemeDensity.comfortable)

proc pinePaperTheme*(mode = ThemeMode.light,
    density = ThemeDensity.comfortable): ThemeSpec =
  ## Warm paper + pine accent.
  ThemeSpec(preset: ThemePreset.pinePaper, mode: mode, density: density)

proc graphiteTheme*(mode = ThemeMode.light,
    density = ThemeDensity.comfortable): ThemeSpec =
  ## Warm paper + ink monochrome accent.
  ThemeSpec(preset: ThemePreset.graphite, mode: mode, density: density)

proc neutralTheme*(mode = ThemeMode.light,
    density = ThemeDensity.comfortable): ThemeSpec =
  ## Pure neutral surface + ink accent.
  ThemeSpec(preset: ThemePreset.neutral, mode: mode, density: density)

proc cobaltTheme*(mode = ThemeMode.light,
    density = ThemeDensity.comfortable): ThemeSpec =
  ## Cool slate surface + tool blue accent.
  ThemeSpec(preset: ThemePreset.cobalt, mode: mode, density: density)

proc controlHeight*(density: ThemeDensity): float64 =
  ## DIP control height for the layout density; independent of theme family.
  case density
  of ThemeDensity.compact: 30.0
  of ThemeDensity.comfortable: 34.0
  of ThemeDensity.spacious: 38.0

proc resolveNativeTheme*(spec: ThemeSpec, systemDark = false): NativeTheme =
  ## Bijection preset x dark -> the eight unified themes. Every field of the
  ## spec is consumed, so nothing a caller stored can be silently dropped.
  ## ThemeMode.system follows the caller's OS dark preference instead of
  ## mutating global state.
  let dark = spec.mode == ThemeMode.dark or
    (spec.mode == ThemeMode.system and systemDark)
  case spec.preset
  of ThemePreset.pinePaper: (if dark: leafDark else: leafLight)
  of ThemePreset.graphite: (if dark: inkDark else: inkLight)
  of ThemePreset.neutral: (if dark: neutralDark else: neutralLight)
  of ThemePreset.cobalt: (if dark: cobaltDark else: cobaltLight)

proc themeSpec*(theme: NativeTheme,
    density = ThemeDensity.comfortable): ThemeSpec =
  ## Exact inverse of `resolveNativeTheme` for the eight unified presets. Any
  ## theme without one concrete preset (the system theme and the four legacy
  ## families) is refused instead of being guessed at.
  var preset: ThemePreset
  case theme
  of leafLight, leafDark: preset = ThemePreset.pinePaper
  of inkLight, inkDark: preset = ThemePreset.graphite
  of neutralLight, neutralDark: preset = ThemePreset.neutral
  of cobaltLight, cobaltDark: preset = ThemePreset.cobalt
  else:
    raise newException(ValueError,
      "theme has no orthogonal preset spec: " & $theme)
  ThemeSpec(preset: preset,
    mode: (if theme.isDarkTheme: ThemeMode.dark else: ThemeMode.light),
    density: density)

proc withColorMode*(theme: NativeTheme, mode: UiColorMode): NativeTheme =
  ## Same family, requested mode. The system theme has no skinned palette.
  let dark = mode == UiColorMode.dark
  case theme
  of systemTheme:
    raise newException(ValueError, "system theme has no runtime color mode")
  of matsuLight, matsuDark: (if dark: matsuDark else: matsuLight)
  of shadcnLight, shadcnDark: (if dark: shadcnDark else: shadcnLight)
  of workbenchLight, workbenchDark: (if dark: workbenchDark else: workbenchLight)
  of galleryLight, galleryDark: (if dark: galleryDark else: galleryLight)
  of leafLight, leafDark: (if dark: leafDark else: leafLight)
  of inkLight, inkDark: (if dark: inkDark else: inkLight)
  of neutralLight, neutralDark: (if dark: neutralDark else: neutralLight)
  of cobaltLight, cobaltDark: (if dark: cobaltDark else: cobaltLight)

proc uiPalette*(theme: NativeTheme): UiPalette =
  ## The full 32-token UI palette each modern family really paints with.
  case theme
  of systemTheme: neutralPalette(UiColorMode.light)
  of matsuLight, matsuDark: matsuUiPalette(theme.uiMode)
  of shadcnLight: static(neutralPalette(UiColorMode.light))
  of shadcnDark: static(neutralPalette(UiColorMode.dark))
  of workbenchLight, workbenchDark: workbenchUiPalette(theme.uiMode)
  of galleryLight, galleryDark: galleryPalette(theme.uiMode)
  of leafLight: static(leafPalette(UiColorMode.light))
  of leafDark: static(leafPalette(UiColorMode.dark))
  of inkLight, inkDark: inkPalette(theme.uiMode)
  of neutralLight, neutralDark: refinedNeutralPalette(theme.uiMode)
  of cobaltLight, cobaltDark: cobaltPalette(theme.uiMode)

proc mixChannel(a, b, weight: float64): float64 = a + (b - a) * weight

proc mixColor(a, b: SrgbColor, weight: float64): SrgbColor =
  ## Convex interpolation of two opaque sRGB colours; never leaves 0..1.
  srgb(mixChannel(a.r, b.r, weight), mixChannel(a.g, b.g, weight),
    mixChannel(a.b, b.b, weight))

proc derivedStatus*(uiPalette: UiPalette, mode: UiColorMode): UiSemanticStatus =
  ## Derive the extended semantic tokens for the families that only carry the
  ## 32 upstream UI tokens. Deterministic; no OS or global state.
  let dark = mode == UiColorMode.dark
  let card = uiPalette[UiColorToken.card]
  let canvas = uiPalette[UiColorToken.background]
  let ink = uiPalette[UiColorToken.foreground]
  func opaque(color: SrgbColor): SrgbColor = srgb(color.r, color.g, color.b)
  let primary = opaque(uiPalette[UiColorToken.primary])
  let destructive = opaque(uiPalette[UiColorToken.destructive])
  let extreme = if dark: srgb(1, 1, 1) else: srgb(0, 0, 0)
  result.accentHover = rgb24(mixColor(primary, extreme, if dark: 0.18 else: 0.22))
  result.borderStrong = rgb24(mixColor(opaque(uiPalette[UiColorToken.input]), ink, 0.25))
  result.textMuted = rgb24(mixColor(opaque(uiPalette[UiColorToken.mutedForeground]),
    canvas, 0.35))
  result.inputBackground = rgb24(mixColor(card, canvas, 0.4))
  let success = if dark: srgb(0x6B/255, 0xC2/255, 0xA0/255)
    else: srgb(0x1E/255, 0x7A/255, 0x56/255)
  let warning = if dark: srgb(0xE5/255, 0xB1/255, 0x5E/255)
    else: srgb(0xA8/255, 0x64/255, 0x14/255)
  result.success = rgb24(success)
  result.successSoft = rgb24(mixColor(success, card, 0.86))
  result.warning = rgb24(warning)
  result.warningSoft = rgb24(mixColor(warning, card, 0.86))
  result.danger = rgb24(destructive)
  result.dangerSoft = rgb24(mixColor(destructive, card, 0.88))
  result.focusRingAlpha = if dark: 0.28 else: 0.20

proc semanticStatus*(theme: NativeTheme): UiSemanticStatus =
  ## Status tints, strong borders, hover and focus alpha per theme.
  case theme
  of systemTheme:
    raise newException(ValueError, "system theme has no semantic status")
  of leafLight, leafDark: leafStatus(theme.uiMode)
  of inkLight, inkDark: inkStatus(theme.uiMode)
  of neutralLight, neutralDark: refinedNeutralStatus(theme.uiMode)
  of cobaltLight, cobaltDark: cobaltStatus(theme.uiMode)
  of matsuLight..workbenchDark, galleryLight..galleryDark:
    derivedStatus(theme.uiPalette, theme.uiMode)

proc presetPalette(theme: NativeTheme): NativePalette =
  # Preset-driven families: one source (uiPalette plus semanticStatus) for
  # both the compact native palette and the standard-component painter.
  let p = theme.uiPalette
  let surface = p[UiColorToken.card]
  let status = theme.semanticStatus
  NativePalette(canvas: rgb24(p[UiColorToken.background]), surface: rgb24(surface),
    panel: rgb24(p[UiColorToken.muted]), ink: rgb24(p[UiColorToken.foreground]),
    muted: rgb24(p[UiColorToken.mutedForeground]),
    line: rgb24(composite(p[UiColorToken.border], surface)),
    controlLine: rgb24(composite(p[UiColorToken.input], surface)),
    accent: rgb24(p[UiColorToken.primary]), accentHover: status.accentHover,
    accentSoft: rgb24(p[UiColorToken.accent]),
    onAccent: rgb24(p[UiColorToken.primaryForeground]),
    danger: rgb24(p[UiColorToken.destructive]))

proc componentPalette(theme: NativeTheme): NativePalette =
  let p = theme.uiPalette
  let surface = p[UiColorToken.card]
  NativePalette(canvas: rgb24(p[UiColorToken.background]), surface: rgb24(surface),
    panel: rgb24(p[if theme.isShadcn: UiColorToken.sidebar else: UiColorToken.muted]),
    ink: rgb24(p[UiColorToken.foreground]),
    muted: rgb24(p[UiColorToken.mutedForeground]),
    line: rgb24(composite(p[UiColorToken.border], surface)),
    controlLine: rgb24(composite(p[UiColorToken.input], surface)),
    accent: rgb24(p[UiColorToken.primary]),
    accentHover: rgb24(composite(srgb(p[UiColorToken.primary].r,
      p[UiColorToken.primary].g, p[UiColorToken.primary].b, 0.9), surface)),
    accentSoft: rgb24(p[UiColorToken.accent]),
    onAccent: rgb24(p[UiColorToken.primaryForeground]),
    danger: rgb24(p[UiColorToken.destructive]))

proc palette*(theme: NativeTheme): NativePalette =
  case theme
  of systemTheme:
    raise newException(ValueError, "system theme has no fixed brand palette")
  of matsuLight:
    NativePalette(canvas: 0xeef1ef, surface: 0xffffff, panel: 0xf7f9f7,
      ink: 0x202923, muted: 0x647168, line: 0xdfe6e0, controlLine: 0x89978d,
      accent: 0x23634d, accentHover: 0x194e3b, accentSoft: 0xe8f0ea,
      onAccent: 0xffffff, danger: 0xad3939)
  of matsuDark:
    NativePalette(canvas: 0x121614, surface: 0x1c211e, panel: 0x222925,
      ink: 0xedf2ee, muted: 0xacb8af, line: 0x37433b, controlLine: 0x74867a,
      accent: 0x9dd5b5, accentHover: 0xb8e5ca, accentSoft: 0x283e30,
      onAccent: 0x142b1e, danger: 0xffaaa4)
  of workbenchLight:
    NativePalette(canvas: 0xf0efed, surface: 0xfbfaf8, panel: 0xf5f4f1,
      ink: 0x272725, muted: 0x62625e, line: 0xe3e1dd, controlLine: 0xc8c5bd,
      accent: 0x353735, accentHover: 0x494c49, accentSoft: 0xe6e4df,
      onAccent: 0xfbfaf8, danger: 0x903d37)
  of workbenchDark:
    NativePalette(canvas: 0x202020, surface: 0x222222, panel: 0x252525,
      ink: 0xeeeeeb, muted: 0xafafaa, line: 0x353535, controlLine: 0x575757,
      accent: 0xe4e4df, accentHover: 0xf2f2ed, accentSoft: 0x363636,
      onAccent: 0x252524, danger: 0xffaaa4)
  # Desktop repaints many native children per resize. Resolve immutable
  # tokens at compile time, not once per WM_CTLCOLOR / WM_ERASEBKGND.
  of shadcnLight: static(componentPalette(shadcnLight))
  of shadcnDark: static(componentPalette(shadcnDark))
  of galleryLight, galleryDark: componentPalette(theme)
  of leafLight: static(presetPalette(leafLight))
  of leafDark: static(presetPalette(leafDark))
  of inkLight..cobaltDark: presetPalette(theme)

proc blendRgb(base, ink, strength: uint32): uint32 =
  for shift in [0, 8, 16]:
    let background = (base shr shift) and 0xff
    let foreground = (ink shr shift) and 0xff
    result = result or (((background * (100 - strength) + foreground * strength) div 100) shl shift)

proc buttonColors*(theme: NativeTheme, primary=false, hot=false,
                   pressed=false, disabled=false): NativeButtonColors =
  let p = palette(theme)
  if disabled:
    return NativeButtonColors(fill: p.panel, border: p.line, text: p.muted)
  if primary:
    let fill = if pressed and (theme.isPinePaper or theme.isShadcn):
        blendRgb(p.accentHover, (if theme.isDarkTheme: 0xFFFFFF'u32 else: 0'u32), 16)
      elif hot or pressed: p.accentHover
      else: p.accent
    return NativeButtonColors(fill: fill, border: fill, text: p.onAccent)
  if theme.isShadcn:
    # Outline stays quiet on hover. Focus is painted separately.
    let fill = if pressed: blendRgb(p.accentSoft, p.ink, 6)
      elif hot: p.accentSoft
      else: p.surface
    return NativeButtonColors(fill: fill, border: p.controlLine, text: p.ink)
  if theme.isPinePaper:
    # A resting action is not an empty field. Reserve the input line for press.
    let fill = if hot or pressed: blendRgb(p.surface, p.accent, if pressed: 13 else: 7)
      else: p.surface
    let edge = if pressed: p.controlLine
      elif hot: blendRgb(p.line, p.accent, 35)
      else: p.line
    return NativeButtonColors(fill: fill, border: edge, text: p.ink)
  NativeButtonColors(fill: (if hot or pressed: p.accentSoft else: p.surface),
    border: (if hot or pressed: p.accent else: p.controlLine), text: p.ink)

proc ghostButtonColors*(theme: NativeTheme, surface: uint32,
                        hot = false, disabled = false, pressed = false): NativeButtonColors =
  let p = palette(theme)
  if theme.isPinePaper:
    let selected = surface == p.accentSoft
    let fill = if disabled or not (hot or pressed): surface
      else: blendRgb(surface, p.accent, if pressed: 15 else: 8)
    let text = if disabled: p.muted
      elif selected: rgb24(theme.uiPalette[UiColorToken.accentForeground])
      else: p.ink
    return NativeButtonColors(fill: fill, border: fill, text: text)
  let fill = if theme.isWorkbench or theme.isUnifiedTheme or theme.isShadcn:
      if disabled: surface
      elif pressed: blendRgb(p.accentSoft, p.ink, 14)
      elif hot and surface == p.accentSoft: blendRgb(surface, p.ink, 8)
      elif hot: p.accentSoft
      else: surface
    elif hot or pressed: p.accentSoft
    else: surface
  NativeButtonColors(fill: fill, border: fill,
    text: (if disabled: p.muted else: p.ink))

proc colorRef*(rgb: uint32): uint32 =
  ## Win32 uses 0x00BBGGRR, not CSS's 0xRRGGBB.
  ((rgb and 0xff) shl 16) or (rgb and 0xff00) or ((rgb shr 16) and 0xff)
