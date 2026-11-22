## Opt-in native appearance. Tokens are logical RGB/DIP, never OS resources.
## The default deliberately remains the platform's system controls.
import ./ui/tokens

type
  NativeTheme* = enum systemTheme, matsuLight, matsuDark, shadcnLight, shadcnDark, workbenchLight, workbenchDark
  NativePalette* = object
    canvas*, surface*, panel*, ink*, muted*, line*, controlLine*: uint32
    accent*, accentHover*, accentSoft*, onAccent*, danger*: uint32
  NativeButtonColors* = object
    fill*, border*, text*: uint32

const
  NativeButtonWidth* = 96.0
  NativeButtonHeight* = 32.0
  NativeButtonRadius* = 5.0
  NativeButtonInset* = 8.0
  NativeButtonIconSize* = 16.0
  NativeButtonIconGap* = 8.0
  NativeInputHeight* = 40.0
  NativeActionGap* = 8.0

proc themeEnabled*(theme: NativeTheme, highContrast: bool): bool =
  theme != systemTheme and not highContrast

proc isShadcn*(theme: NativeTheme): bool = theme in {shadcnLight, shadcnDark}
proc isWorkbench*(theme: NativeTheme): bool = theme in {workbenchLight, workbenchDark}
proc isDarkTheme*(theme: NativeTheme): bool = theme in {matsuDark, shadcnDark, workbenchDark}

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
  of shadcnLight, shadcnDark:
    let p = neutralPalette(if theme == shadcnDark: UiColorMode.dark else: UiColorMode.light)
    let surface = p[UiColorToken.card]
    NativePalette(canvas: rgb24(p[UiColorToken.background]), surface: rgb24(surface),
      panel: rgb24(p[UiColorToken.muted]), ink: rgb24(p[UiColorToken.foreground]),
      muted: rgb24(p[UiColorToken.mutedForeground]),
      line: rgb24(composite(p[UiColorToken.border], surface)),
      controlLine: rgb24(composite(p[UiColorToken.input], surface)),
      accent: rgb24(p[UiColorToken.primary]),
      accentHover: rgb24(composite(srgb(p[UiColorToken.primary].r,
        p[UiColorToken.primary].g, p[UiColorToken.primary].b, 0.9), surface)),
      accentSoft: rgb24(p[UiColorToken.accent]),
      onAccent: rgb24(p[UiColorToken.primaryForeground]),
      danger: rgb24(p[UiColorToken.destructive]))

proc buttonColors*(theme: NativeTheme, primary=false, hot=false,
                   pressed=false, disabled=false): NativeButtonColors =
  let p = palette(theme)
  if disabled:
    return NativeButtonColors(fill: p.panel, border: p.line, text: p.muted)
  if primary:
    let fill = if hot or pressed: p.accentHover else: p.accent
    return NativeButtonColors(fill: fill, border: fill, text: p.onAccent)
  NativeButtonColors(fill: (if hot or pressed: p.accentSoft else: p.surface),
    border: (if hot or pressed: p.accent else: p.controlLine), text: p.ink)

proc blendRgb(base, ink, strength: uint32): uint32 =
  for shift in [0, 8, 16]:
    let background = (base shr shift) and 0xff
    let foreground = (ink shr shift) and 0xff
    result = result or (((background * (100 - strength) + foreground * strength) div 100) shl shift)

proc ghostButtonColors*(theme: NativeTheme, surface: uint32,
                        hot = false, disabled = false, pressed = false): NativeButtonColors =
  let p = palette(theme)
  let fill = if theme.isWorkbench:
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
