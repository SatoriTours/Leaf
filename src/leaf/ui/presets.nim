## Unified semantic color presets for Leaf's modern desktop theme engine.
## Pure logical RGB/sRGB tokens; no OS handles or platform dependencies.
import ./tokens

type
  UiSemanticStatus* = object
    ## Extended desktop semantic tokens: status tints, strong borders, hover and focus alpha.
    accentHover*: uint32
    borderStrong*: uint32
    textMuted*: uint32
    inputBackground*: uint32
    success*, successSoft*: uint32
    warning*, warningSoft*: uint32
    danger*, dangerSoft*: uint32
    focusRingAlpha*: float64

proc hexSrgb*(hex: uint32, a = 1.0): SrgbColor =
  srgb(float64((hex shr 16) and 255) / 255.0,
    float64((hex shr 8) and 255) / 255.0,
    float64(hex and 255) / 255.0, a)

proc buildPalette(bg, fg, card, muted, mutedFg, secondary, accent, accentFg,
    primary, primaryFg, destructive, border, input, ring, sidebar: uint32): UiPalette =
  result[UiColorToken.background] = hexSrgb(bg)
  result[UiColorToken.foreground] = hexSrgb(fg)
  result[UiColorToken.card] = hexSrgb(card)
  result[UiColorToken.cardForeground] = hexSrgb(fg)
  result[UiColorToken.popover] = hexSrgb(card)
  result[UiColorToken.popoverForeground] = hexSrgb(fg)
  result[UiColorToken.primary] = hexSrgb(primary)
  result[UiColorToken.primaryForeground] = hexSrgb(primaryFg)
  result[UiColorToken.secondary] = hexSrgb(secondary)
  result[UiColorToken.secondaryForeground] = hexSrgb(fg)
  result[UiColorToken.muted] = hexSrgb(muted)
  result[UiColorToken.mutedForeground] = hexSrgb(mutedFg)
  result[UiColorToken.accent] = hexSrgb(accent)
  result[UiColorToken.accentForeground] = hexSrgb(accentFg)
  result[UiColorToken.destructive] = hexSrgb(destructive)
  result[UiColorToken.border] = hexSrgb(border)
  result[UiColorToken.input] = hexSrgb(input)
  result[UiColorToken.ring] = hexSrgb(ring)
  result[UiColorToken.chart1] = hexSrgb(primary)
  result[UiColorToken.chart2] = hexSrgb(accentFg)
  result[UiColorToken.chart3] = hexSrgb(mutedFg)
  result[UiColorToken.chart4] = hexSrgb(input)
  result[UiColorToken.chart5] = hexSrgb(destructive)
  result[UiColorToken.sidebar] = hexSrgb(sidebar)
  result[UiColorToken.sidebarForeground] = hexSrgb(fg)
  result[UiColorToken.sidebarPrimary] = hexSrgb(primary)
  result[UiColorToken.sidebarPrimaryForeground] = hexSrgb(primaryFg)
  result[UiColorToken.sidebarAccent] = hexSrgb(accent)
  result[UiColorToken.sidebarAccentForeground] = hexSrgb(accentFg)
  result[UiColorToken.sidebarBorder] = hexSrgb(border)
  result[UiColorToken.sidebarRing] = hexSrgb(ring)

proc leafPalette*(mode: UiColorMode): UiPalette =
  ## A1: Warm Paper + Pine (default modern Leaf aesthetic).
  if mode == UiColorMode.dark:
    buildPalette(
      bg = 0x171918'u32, fg = 0xECEFEA'u32, card = 0x232725'u32,
      muted = 0x1D201E'u32, mutedFg = 0xA6B0A9'u32, secondary = 0x272C29'u32,
      accent = 0x22372E'u32, accentFg = 0x8AD7B8'u32,
      primary = 0x6BC2A0'u32, primaryFg = 0x10241B'u32,
      destructive = 0xEF7B7B'u32, border = 0x2F3532'u32, input = 0x434C47'u32,
      ring = 0x6BC2A0'u32, sidebar = 0x171918'u32)
  else:
    buildPalette(
      bg = 0xF2F1EE'u32, fg = 0x1F2421'u32, card = 0xFFFFFF'u32,
      muted = 0xF7F6F3'u32, mutedFg = 0x5E6660'u32, secondary = 0xEAE8E2'u32,
      accent = 0xE4EFE9'u32, accentFg = 0x1B4F3D'u32,
      primary = 0x24634E'u32, primaryFg = 0xFFFFFF'u32,
      destructive = 0xC23B3B'u32, border = 0xE4E2DC'u32, input = 0xCECBC2'u32,
      ring = 0x24634E'u32, sidebar = 0xF2F1EE'u32)

proc leafStatus*(mode: UiColorMode): UiSemanticStatus =
  if mode == UiColorMode.dark:
    UiSemanticStatus(
      accentHover: 0x8AD7B8'u32, borderStrong: 0x4F5954'u32,
      textMuted: 0x758078'u32, inputBackground: 0x1A1D1B'u32,
      success: 0x6BC2A0'u32, successSoft: 0x1D332A'u32,
      warning: 0xE5B15E'u32, warningSoft: 0x352B1B'u32,
      danger: 0xEF7B7B'u32, dangerSoft: 0x3A2223'u32,
      focusRingAlpha: 0.26)
  else:
    UiSemanticStatus(
      accentHover: 0x1B4F3D'u32, borderStrong: 0xBCB8AE'u32,
      textMuted: 0x8B938D'u32, inputBackground: 0xFFFFFF'u32,
      success: 0x1E7A56'u32, successSoft: 0xE5F4EC'u32,
      warning: 0xA86414'u32, warningSoft: 0xFBF1E1'u32,
      danger: 0xC23B3B'u32, dangerSoft: 0xFBEAEA'u32,
      focusRingAlpha: 0.22)

proc inkPalette*(mode: UiColorMode): UiPalette =
  ## A2: Warm Paper + Ink Monochrome.
  if mode == UiColorMode.dark:
    buildPalette(
      bg = 0x1A1A19'u32, fg = 0xEFEFE9'u32, card = 0x262624'u32,
      muted = 0x20201E'u32, mutedFg = 0xAEAEA6'u32, secondary = 0x2B2B28'u32,
      accent = 0x343430'u32, accentFg = 0xF5F5F0'u32,
      primary = 0xE8E7E1'u32, primaryFg = 0x1E1E1C'u32,
      destructive = 0xEE807B'u32, border = 0x333330'u32, input = 0x4A4A45'u32,
      ring = 0xE8E7E1'u32, sidebar = 0x1A1A19'u32)
  else:
    buildPalette(
      bg = 0xF2F1EE'u32, fg = 0x222220'u32, card = 0xFFFFFF'u32,
      muted = 0xF7F6F3'u32, mutedFg = 0x62615C'u32, secondary = 0xEAE8E3'u32,
      accent = 0xE7E5DF'u32, accentFg = 0x1F1F1D'u32,
      primary = 0x272725'u32, primaryFg = 0xFAFAF8'u32,
      destructive = 0xBA3B37'u32, border = 0xE5E3DD'u32, input = 0xCFCBC3'u32,
      ring = 0x272725'u32, sidebar = 0xF2F1EE'u32)

proc inkStatus*(mode: UiColorMode): UiSemanticStatus =
  if mode == UiColorMode.dark:
    UiSemanticStatus(
      accentHover: 0xF5F5F0'u32, borderStrong: 0x575751'u32,
      textMuted: 0x7C7C75'u32, inputBackground: 0x1C1C1A'u32,
      success: 0x70C29B'u32, successSoft: 0x1F3228'u32,
      warning: 0xE3B063'u32, warningSoft: 0x362C1C'u32,
      danger: 0xEE807B'u32, dangerSoft: 0x3B2323'u32,
      focusRingAlpha: 0.22)
  else:
    UiSemanticStatus(
      accentHover: 0x3D3D39'u32, borderStrong: 0xBCB8AE'u32,
      textMuted: 0x908E87'u32, inputBackground: 0xFFFFFF'u32,
      success: 0x227852'u32, successSoft: 0xE8F3EC'u32,
      warning: 0xA66518'u32, warningSoft: 0xFAF0E2'u32,
      danger: 0xBA3B37'u32, dangerSoft: 0xFAEAE9'u32,
      focusRingAlpha: 0.18)

proc refinedNeutralPalette*(mode: UiColorMode): UiPalette =
  ## B: Pure Neutral (Linear / macOS style).
  if mode == UiColorMode.dark:
    buildPalette(
      bg = 0x131316'u32, fg = 0xF2F2F5'u32, card = 0x202025'u32,
      muted = 0x19191D'u32, mutedFg = 0xA1A3B0'u32, secondary = 0x26262D'u32,
      accent = 0x2C2C34'u32, accentFg = 0xFFFFFF'u32,
      primary = 0xF2F2F5'u32, primaryFg = 0x141418'u32,
      destructive = 0xF1757E'u32, border = 0x2D2D35'u32, input = 0x42434E'u32,
      ring = 0xF2F2F5'u32, sidebar = 0x131316'u32)
  else:
    buildPalette(
      bg = 0xF4F4F6'u32, fg = 0x18181B'u32, card = 0xFFFFFF'u32,
      muted = 0xFAFAFB'u32, mutedFg = 0x5A5C66'u32, secondary = 0xECECF0'u32,
      accent = 0xEAEAEF'u32, accentFg = 0x18181B'u32,
      primary = 0x18181B'u32, primaryFg = 0xFFFFFF'u32,
      destructive = 0xC9343E'u32, border = 0xE6E6EA'u32, input = 0xD0D1D8'u32,
      ring = 0x18181B'u32, sidebar = 0xF4F4F6'u32)

proc refinedNeutralStatus*(mode: UiColorMode): UiSemanticStatus =
  if mode == UiColorMode.dark:
    UiSemanticStatus(
      accentHover: 0xFFFFFF'u32, borderStrong: 0x505260'u32,
      textMuted: 0x707382'u32, inputBackground: 0x16161A'u32,
      success: 0x5DC996'u32, successSoft: 0x193126'u32,
      warning: 0xE9B35C'u32, warningSoft: 0x342A19'u32,
      danger: 0xF1757E'u32, dangerSoft: 0x3A2024'u32,
      focusRingAlpha: 0.22)
  else:
    UiSemanticStatus(
      accentHover: 0x2E2E35'u32, borderStrong: 0xBDBFC8'u32,
      textMuted: 0x8B8E98'u32, inputBackground: 0xFFFFFF'u32,
      success: 0x16794F'u32, successSoft: 0xE6F4ED'u32,
      warning: 0xA86010'u32, warningSoft: 0xFDF2E2'u32,
      danger: 0xC9343E'u32, dangerSoft: 0xFDEBED'u32,
      focusRingAlpha: 0.18)

proc cobaltPalette*(mode: UiColorMode): UiPalette =
  ## C: Cool Slate + Tool Blue (IDE / Pro Tool).
  if mode == UiColorMode.dark:
    buildPalette(
      bg = 0x12171F'u32, fg = 0xEAF0F8'u32, card = 0x1E2633'u32,
      muted = 0x171E28'u32, mutedFg = 0x9EACC0'u32, secondary = 0x242F40'u32,
      accent = 0x1E3154'u32, accentFg = 0x92BAFF'u32,
      primary = 0x4B8BFF'u32, primaryFg = 0xFFFFFF'u32,
      destructive = 0xF27482'u32, border = 0x2B3647'u32, input = 0x3E4D63'u32,
      ring = 0x4B8BFF'u32, sidebar = 0x12171F'u32)
  else:
    buildPalette(
      bg = 0xF3F6FA'u32, fg = 0x1B2330'u32, card = 0xFFFFFF'u32,
      muted = 0xF8FAFD'u32, mutedFg = 0x556377'u32, secondary = 0xEAEFF7'u32,
      accent = 0xE8F0FE'u32, accentFg = 0x1D4ED8'u32,
      primary = 0x2563EB'u32, primaryFg = 0xFFFFFF'u32,
      destructive = 0xCC3344'u32, border = 0xE1E7F0'u32, input = 0xC8D3E3'u32,
      ring = 0x2563EB'u32, sidebar = 0xF3F6FA'u32)

proc cobaltStatus*(mode: UiColorMode): UiSemanticStatus =
  if mode == UiColorMode.dark:
    UiSemanticStatus(
      accentHover: 0x74A6FF'u32, borderStrong: 0x4C5D76'u32,
      textMuted: 0x6C7C94'u32, inputBackground: 0x141B24'u32,
      success: 0x58C897'u32, successSoft: 0x173227'u32,
      warning: 0xEBB55E'u32, warningSoft: 0x352B19'u32,
      danger: 0xF27482'u32, dangerSoft: 0x3B2026'u32,
      focusRingAlpha: 0.28)
  else:
    UiSemanticStatus(
      accentHover: 0x1D4ED8'u32, borderStrong: 0xB4C2D6'u32,
      textMuted: 0x8493A8'u32, inputBackground: 0xFFFFFF'u32,
      success: 0x167A52'u32, successSoft: 0xE6F5EE'u32,
      warning: 0xB06210'u32, warningSoft: 0xFEF2E1'u32,
      danger: 0xCC3344'u32, dangerSoft: 0xFDEBED'u32,
      focusRingAlpha: 0.22)

proc matsuUiPalette*(mode: UiColorMode): UiPalette =
  ## Full 32-token UI palette matching legacy Matsu colors so Matsu apps unlock every standard component.
  if mode == UiColorMode.dark:
    buildPalette(
      bg = 0x121614'u32, fg = 0xEDF2EE'u32, card = 0x1C211E'u32,
      muted = 0x222925'u32, mutedFg = 0xACB8AF'u32, secondary = 0x222925'u32,
      accent = 0x283E30'u32, accentFg = 0x9DD5B5'u32,
      primary = 0x9DD5B5'u32, primaryFg = 0x142B1E'u32,
      destructive = 0xFFAAA4'u32, border = 0x37433B'u32, input = 0x74867A'u32,
      ring = 0x9DD5B5'u32, sidebar = 0x121614'u32)
  else:
    buildPalette(
      bg = 0xEEF1EF'u32, fg = 0x202923'u32, card = 0xFFFFFF'u32,
      muted = 0xF7F9F7'u32, mutedFg = 0x647168'u32, secondary = 0xE8F0EA'u32,
      accent = 0xE8F0EA'u32, accentFg = 0x23634D'u32,
      primary = 0x23634D'u32, primaryFg = 0xFFFFFF'u32,
      destructive = 0xAD3939'u32, border = 0xDFE6E0'u32, input = 0x89978D'u32,
      ring = 0x23634D'u32, sidebar = 0xEEF1EF'u32)

proc workbenchUiPalette*(mode: UiColorMode): UiPalette =
  ## Full 32-token UI palette matching legacy Workbench colors so Workbench apps unlock every standard component.
  if mode == UiColorMode.dark:
    buildPalette(
      bg = 0x202020'u32, fg = 0xEEEEEB'u32, card = 0x222222'u32,
      muted = 0x252525'u32, mutedFg = 0xAFAFAA'u32, secondary = 0x2B2B2B'u32,
      accent = 0x363636'u32, accentFg = 0xEEEEEB'u32,
      primary = 0xE4E4DF'u32, primaryFg = 0x252524'u32,
      destructive = 0xFFAAA4'u32, border = 0x353535'u32, input = 0x575757'u32,
      ring = 0xE4E4DF'u32, sidebar = 0x202020'u32)
  else:
    buildPalette(
      bg = 0xF0EFED'u32, fg = 0x272725'u32, card = 0xFBFAF8'u32,
      muted = 0xF5F4F1'u32, mutedFg = 0x62625E'u32, secondary = 0xECEAE5'u32,
      accent = 0xE6E4DF'u32, accentFg = 0x272725'u32,
      primary = 0x353735'u32, primaryFg = 0xFBFAF8'u32,
      destructive = 0x903D37'u32, border = 0xE3E1DD'u32, input = 0xC8C5BD'u32,
      ring = 0x353735'u32, sidebar = 0xF0EFED'u32)
