import ./tokens

const
  GalleryControlRadius* = 6.0
  GalleryBodyFontSize* = 14.0
  GalleryButtonIconSize* = 14.0
  GalleryButtonIconGap* = 6.0

proc galleryPalette*(mode: UiColorMode): UiPalette =
  let dark = mode == UiColorMode.dark
  template color(token: UiColorToken, lightRgb, darkRgb: uint32) =
    let hex = if dark: darkRgb else: lightRgb
    result[token] = srgb(float64((hex shr 16) and 255)/255,
      float64((hex shr 8) and 255)/255,float64(hex and 255)/255)
  color(UiColorToken.background,0xf4f6f9,0x141920)
  color(UiColorToken.foreground,0x202631,0xe7edf6)
  color(UiColorToken.card,0xffffff,0x1c232d)
  color(UiColorToken.cardForeground,0x202631,0xe7edf6)
  color(UiColorToken.popover,0xffffff,0x1c232d)
  color(UiColorToken.popoverForeground,0x202631,0xe7edf6)
  color(UiColorToken.primary,0x245de7,0x346de9)
  color(UiColorToken.primaryForeground,0xffffff,0xffffff)
  color(UiColorToken.secondary,0xedf1f7,0x252f3c)
  color(UiColorToken.secondaryForeground,0x202631,0xe7edf6)
  color(UiColorToken.muted,0xf8f9fc,0x191f28)
  color(UiColorToken.mutedForeground,0x566478,0xa6b3c7)
  color(UiColorToken.accent,0xe9f0fe,0x25365c)
  color(UiColorToken.accentForeground,0x1c52cb,0xa4c1ff)
  color(UiColorToken.destructive,0xc93043,0xb73348)
  color(UiColorToken.border,0xdbe2ec,0x343f4f)
  color(UiColorToken.input,0xc3cddd,0x49566a)
  color(UiColorToken.ring,0x2865ed,0x92b5ff)
  # Keep the palette fully defined; chart roles are not yet native Gallery features.
  for token in UiColorToken.chart1..UiColorToken.chart5: result[token] = result[UiColorToken.primary]
  for (token, source) in [(UiColorToken.sidebar, UiColorToken.card),
      (UiColorToken.sidebarForeground,UiColorToken.foreground),
      (UiColorToken.sidebarPrimary,UiColorToken.primary),
      (UiColorToken.sidebarPrimaryForeground,UiColorToken.primaryForeground),
      (UiColorToken.sidebarAccent,UiColorToken.accent),
      (UiColorToken.sidebarAccentForeground,UiColorToken.accentForeground),
      (UiColorToken.sidebarBorder,UiColorToken.border),
      (UiColorToken.sidebarRing,UiColorToken.ring)]:
    result[token] = result[source]
