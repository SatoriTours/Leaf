## Stage 1 theme engine: one semantic source for every modern family.
import std/[math, options, tables, unittest]
import leaf/[core, styles, backend, host_protocol, native_theme, overlay_protocol,
  select_protocol, popover_protocol, scroll_area_protocol]
import leaf/backends/win32/capabilities
import leaf/ui as standard
import leaf/ui/[appearance, gallery_tokens, presets, theme, tokens]

const ModernThemes = [matsuLight, matsuDark, shadcnLight, shadcnDark,
  workbenchLight, workbenchDark, galleryLight, galleryDark,
  leafLight, leafDark, inkLight, inkDark, neutralLight, neutralDark,
  cobaltLight, cobaltDark]
const ModernFamilies = [matsuLight, shadcnLight, workbenchLight, galleryLight,
  leafLight, inkLight, neutralLight, cobaltLight]

type
  ## The exact proc shapes third-party painters and persisted callbacks were
  ## written against. They must stay assignable forever.
  LegacyButtonAppearance = proc(mode: UiColorMode, variant: UiVariant,
    surface: SrgbColor, hot, disabled: bool): UiPaintColors
  LegacyCheckAppearance = proc(mode: UiColorMode, role: UiRole,
    surface: SrgbColor, checked, disabled, invalid: bool): UiCheckColors
  LegacyBadgeAppearance = proc(mode: UiColorMode, variant: UiVariant,
    surface: SrgbColor, gallery: bool): UiPaintColors
  LegacyBadgeAppearance3 = proc(mode: UiColorMode, variant: UiVariant,
    surface: SrgbColor): UiPaintColors

proc themeToken(theme: NativeTheme, token: UiColorToken): uint32 =
  rgb24(theme.uiPalette[token])

proc mounted(h, parent: uint64, node: Node): MountedEntity =
  MountedEntity(handle: NodeHandle(h), parent: NodeHandle(parent), kind: node.kind,
    props: normalizeProps(node))

proc tree(items: varargs[MountedEntity]): Table[NodeHandle, MountedEntity] =
  for item in items: result[item.handle] = item

proc contrast(a, b: uint32): float64 =
  proc luminance(rgb: uint32): float64 =
    proc channel(shift: int): float64 =
      let c = float64((rgb shr shift) and 255) / 255
      if c <= 0.04045: c / 12.92 else: pow((c + 0.055) / 1.055, 2.4)
    0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
  let x = luminance(a)
  let y = luminance(b)
  (max(x, y) + 0.05) / (min(x, y) + 0.05)

suite "unified preset palettes":
  test "Pine Paper keeps controls, focus and small copy readable on each plane":
    for theme in [leafLight, leafDark]:
      let p = theme.palette
      check p.controlLine == theme.themeToken(UiColorToken.input)
      check contrast(p.controlLine, p.surface) >= 3
      check contrast(p.controlLine, p.canvas) >= 3
      check contrast(p.line, p.surface) < 1.3
      check p.panel != p.canvas and p.panel != p.surface
      check contrast(p.accentSoft, p.canvas) >= 1.1
      check contrast(p.accentSoft, p.panel) >= 1.15
      for plane in [p.canvas, p.panel, p.surface, p.accentSoft]:
        check contrast(p.ink, plane) >= 7
        check contrast(p.muted, plane) >= 4.5
        check contrast(p.accent, plane) >= 3
        let hover = ghostButtonColors(theme, plane, hot=true)
        let down = ghostButtonColors(theme, plane, pressed=true)
        check hover.fill != plane
        check down.fill notin [plane, hover.fill]
        for face in [hover, down]:
          check contrast(face.text, face.fill) >= 4.5
      for variant in UiVariant:
        let surface = hexSrgb(p.surface)
        let idle = buttonAppearance(theme, variant, surface)
        let hover = buttonAppearance(theme, variant, surface, hot=true)
        let down = buttonAppearance(theme, variant, surface, hot=true, disabled=false, pressed=true)
        let off = buttonAppearance(theme, variant, surface, disabled=true)
        check idle != hover
        check down != hover
        check off == buttonAppearance(theme, variant, surface, hot=true, disabled=true, pressed=true)
        check contrast(idle.ring, p.surface) >= 3
        for face in [idle, hover, down, off]:
          check contrast(face.text, face.fill) >= 4.5
      let danger = badgeAppearance(theme, UiVariant.destructive, hexSrgb(p.surface))
      check contrast(danger.text, danger.fill) >= 4.5
      check contrast(p.danger, p.surface) >= 4.5
      check contrast(p.ink, theme.semanticStatus.inputBackground) >= 7
      check not themeEnabled(theme, true)

  test "Pine Paper secondary actions stay quieter than fields, not focus or errors":
    for theme in [leafLight, leafDark]:
      let p = theme.palette
      let idle = buttonColors(theme)
      let hover = buttonColors(theme, hot=true)
      let down = buttonColors(theme, pressed=true)
      check idle.border == p.line
      check contrast(idle.border, idle.fill) < contrast(p.controlLine, idle.fill)
      check hover.border != idle.border
      check down.border != hover.border
      for plane in [p.canvas, p.panel, p.surface, p.accentSoft]:
        let base = hexSrgb(plane)
        let outline = buttonAppearance(theme, UiVariant.outline, base)
        let invalid = checkAppearance(theme, UiRole.checkbox, base, invalid=true)
        check outline.border == idle.border
        check contrast(outline.ring, plane) >= 3
        check contrast(invalid.ring, plane) >= 3
        check invalid.ring != outline.ring
        check invalid.border == p.danger

  test "leaf preset resolves its warm paper and pine values in both modes":
    let light = themeToken(leafLight, UiColorToken.background)
    check light == 0xF2F1EE'u32
    check themeToken(leafLight, UiColorToken.card) == 0xFFFFFF'u32
    check themeToken(leafLight, UiColorToken.primary) == 0x24634E'u32
    check themeToken(leafLight, UiColorToken.destructive) == 0xAD3939'u32
    check themeToken(leafDark, UiColorToken.background) == 0x18191A'u32
    check themeToken(leafDark, UiColorToken.primary) == 0x6BC2A0'u32
    check themeToken(leafDark, UiColorToken.primaryForeground) == 0x10241B'u32

  test "ink, neutral and cobalt presets stay distinct from each other":
    check themeToken(inkLight, UiColorToken.primary) == 0x272725'u32
    check themeToken(inkDark, UiColorToken.primary) == 0xE8E7E1'u32
    check themeToken(neutralLight, UiColorToken.background) == 0xF4F4F6'u32
    check themeToken(neutralDark, UiColorToken.background) == 0x131316'u32
    check themeToken(cobaltLight, UiColorToken.primary) == 0x2563EB'u32
    check themeToken(cobaltDark, UiColorToken.primary) == 0x4B8BFF'u32
    for (a, b) in [(inkLight, neutralLight), (neutralLight, cobaltLight),
        (cobaltLight, leafLight)]:
      check themeToken(a, UiColorToken.primary) != themeToken(b, UiColorToken.primary)

  test "the compact native palette mirrors uiPalette and semanticStatus":
    check palette(leafLight).canvas == 0xF2F1EE'u32
    check palette(leafLight).surface == 0xFFFFFF'u32
    check palette(leafLight).panel == 0xF9F8F5'u32
    check palette(leafLight).ink == 0x1F2421'u32
    check palette(leafLight).muted == 0x5E6660'u32
    check palette(leafLight).accent == 0x24634E'u32
    check palette(leafLight).accentHover == 0x1B4F3D'u32
    check palette(leafLight).accentSoft == themeToken(leafLight, UiColorToken.accent)
    check palette(leafLight).onAccent == 0xFFFFFF'u32
    check palette(leafLight).danger == 0xAD3939'u32
    check palette(leafDark).canvas == 0x18191A'u32
    check palette(leafDark).accent == 0x6BC2A0'u32
    check palette(leafDark).accentHover == 0x8AD7B8'u32
    check palette(cobaltLight).accentHover == 0x1D4ED8'u32
    check palette(cobaltDark).accentHover == 0x74A6FF'u32
    check palette(neutralLight).accentHover == 0x2E2E35'u32
    check palette(inkDark).accentHover == 0xF5F5F0'u32

  test "semantic status is the real preset token set, never a placeholder":
    let light = semanticStatus(leafLight)
    check light.accentHover == 0x1B4F3D'u32
    check light.success == 0x1E7A56'u32
    check light.successSoft == 0xE5F4EC'u32
    check light.warning == 0xA86414'u32
    check light.danger == 0xAD3939'u32
    check light.borderStrong == 0x68756E'u32
    check light.focusRingAlpha == 0.75
    let dark = semanticStatus(leafDark)
    check dark.accentHover == 0x8AD7B8'u32
    check dark.dangerSoft == 0x3A2223'u32
    check dark.focusRingAlpha == 0.75
    check semanticStatus(cobaltDark).accentHover == 0x74A6FF'u32
    check semanticStatus(inkLight).danger == 0xBA3B37'u32
    check semanticStatus(neutralLight).success == 0x16794F'u32
    expect ValueError:
      discard semanticStatus(systemTheme)

  test "legacy families keep their exact palette and derive real status tokens":
    check palette(matsuLight).accent == 0x23634d'u32
    check palette(matsuDark).surface == 0x1c211e'u32
    check palette(shadcnLight).accent ==
      rgb24(neutralPalette(UiColorMode.light)[UiColorToken.primary])
    check palette(galleryDark).canvas == 0x141920'u32
    check themeToken(galleryLight, UiColorToken.primary) == 0x245DE7'u32
    check themeToken(workbenchDark, UiColorToken.background) == 0x202020'u32
    for theme in [matsuLight, shadcnDark, workbenchLight, galleryDark]:
      let status = semanticStatus(theme)
      check status.accentHover != 0'u32
      check status.accentHover != palette(theme).accent
      check status.danger == palette(theme).danger
      check status.focusRingAlpha > 0.0 and status.focusRingAlpha < 1.0
    expect ValueError:
      discard palette(systemTheme)
    check themeToken(systemTheme, UiColorToken.background) ==
      rgb24(neutralPalette(UiColorMode.light)[UiColorToken.background])

suite "orthogonal theme configuration":
  test "four presets map onto the eight modern themes":
    check defaultTheme().mode == ThemeMode.light
    check defaultTheme().preset == ThemePreset.pinePaper
    check defaultTheme().surface == SurfacePreset.warm
    check defaultTheme().accent == AccentPreset.pine
    check defaultTheme().density == ThemeDensity.comfortable
    check resolveNativeTheme(defaultTheme()) == leafLight
    check resolveNativeTheme(pinePaperTheme(ThemeMode.dark)) == leafDark
    check resolveNativeTheme(graphiteTheme()) == inkLight
    check resolveNativeTheme(graphiteTheme(ThemeMode.dark)) == inkDark
    check resolveNativeTheme(neutralTheme()) == neutralLight
    check resolveNativeTheme(neutralTheme(ThemeMode.dark)) == neutralDark
    check resolveNativeTheme(cobaltTheme()) == cobaltLight
    check resolveNativeTheme(cobaltTheme(ThemeMode.dark)) == cobaltDark

  test "system mode follows the reported OS preference only":
    let spec = ThemeSpec(preset: ThemePreset.pinePaper,
      mode: ThemeMode.system, density: ThemeDensity.comfortable)
    check resolveNativeTheme(spec) == leafLight
    check resolveNativeTheme(spec, systemDark = true) == leafDark
    check resolveNativeTheme(ThemeSpec(preset: ThemePreset.cobalt,
      mode: ThemeMode.system, density: ThemeDensity.comfortable),
      systemDark = true) == cobaltDark

  test "density is a layout decision independent of the palette":
    check controlHeight(ThemeDensity.compact) == 30.0
    check controlHeight(ThemeDensity.comfortable) == 34.0
    check controlHeight(ThemeDensity.spacious) == 38.0

  test "application keeps spec and resolved theme in one accepted choice":
    let app = Application(title: "Spec", width: 320, height: 200)
    check app.nativeTheme == shadcnLight
    check app.themeSpec.isNone
    check app.themeDensity == ThemeDensity.comfortable
    let spec = cobaltTheme(ThemeMode.dark, ThemeDensity.spacious)
    let themed = app.withTheme(spec)
    check themed.nativeTheme == cobaltDark
    check themed.themeSpec.isSome
    check themed.themeSpec.get.mode == ThemeMode.dark
    check themed.themeSpec.get.accent == AccentPreset.blue
    check themed.themeDensity == ThemeDensity.spacious
    check themed.title == app.title
    check app.nativeTheme == shadcnLight
    check app.themeSpec.isNone
    check app.withTheme(graphiteTheme(), systemDark = true).nativeTheme == inkLight
    # The legacy entry point stays compatible and clears the spec.
    let legacy = themed.withNativeTheme(matsuLight)
    check legacy.nativeTheme == matsuLight
    check legacy.themeSpec.isNone
    check legacy.themeDensity == ThemeDensity.comfortable

suite "theme family and color mode":
  test "every modern family owns one light and one dark member":
    for theme in ModernFamilies:
      let dark = theme.withColorMode(UiColorMode.dark)
      let light = theme.withColorMode(UiColorMode.light)
      check sameThemeFamily(theme, dark)
      check sameThemeFamily(theme, light)
      check dark.isDarkTheme
      check not light.isDarkTheme
      check dark.uiMode == UiColorMode.dark
      check light.uiMode == UiColorMode.light
      check dark.withColorMode(UiColorMode.light) == light
      check themeFamily(dark) == themeFamily(light)
      check theme.hasRuntimeUiTheme
      check theme.isModernUiTheme
    check themeFamily(systemTheme) == familySystem
    check themeFamily(leafLight) == familyLeaf
    check themeFamily(inkDark) == familyInk
    check themeFamily(neutralLight) == familyNeutral
    check themeFamily(cobaltDark) == familyCobalt
    check sameThemeFamily(inkDark, neutralLight) == false
    check sameThemeFamily(galleryDark, workbenchDark) == false
    check not systemTheme.hasRuntimeUiTheme
    check not systemTheme.isModernUiTheme

  test "the system theme refuses a runtime color mode instead of guessing":
    expect ValueError:
      discard systemTheme.withColorMode(UiColorMode.dark)

  test "the unified families are exactly the eight appended presets":
    for theme in [leafLight, leafDark, inkLight, inkDark, neutralLight,
        neutralDark, cobaltLight, cobaltDark]:
      check theme.isUnifiedTheme
      check ord(theme) >= ord(leafLight)
    for theme in [shadcnLight, galleryDark, matsuDark, workbenchLight]:
      check not theme.isUnifiedTheme
    check ord(leafLight) == 9
    check ord(cobaltDark) == 16

suite "unified appearance resolution":
  test "checked Toggle keeps selection through hover and press, disabled wins":
    for theme in [leafLight, leafDark, galleryLight, workbenchDark]:
      let p = theme.palette
      let surface = hexSrgb(p.surface)
      let idle = toggleAppearance(theme, surface, selected=true)
      let hover = toggleAppearance(theme, surface, selected=true, hot=true)
      let down = toggleAppearance(theme, surface, selected=true, pressed=true)
      check idle.fill == p.accentSoft
      for face in [idle, hover, down]:
        if theme.isPinePaper: check face.border == face.fill
        else: check face.border == p.accent
        check face.text == theme.themeToken(UiColorToken.accentForeground)
      if theme in {leafLight, leafDark}:
        check hover.fill != idle.fill
        check down.fill notin [idle.fill, hover.fill]
        check down == toggleAppearance(theme, surface, selected=true, hot=true, pressed=true)
        for face in [idle, hover, down]:
          check contrast(face.text, face.fill) >= 4.5
      else:
        check idle == hover
        check idle == down
      check toggleAppearance(theme, surface, selected=false, hot=true) ==
        buttonAppearance(theme, UiVariant.outline, surface, hot=true)
      check toggleAppearance(theme, surface, selected=true, hot=true, disabled=true, pressed=true) ==
        buttonAppearance(theme, UiVariant.outline, surface, hot=true, disabled=true, pressed=true)

  test "primary, hover, outline and ghost read the theme's own palette":
    let white = srgb(1, 1, 1)
    check buttonAppearance(leafLight, UiVariant.default, white).fill == 0x24634E'u32
    check buttonAppearance(leafLight, UiVariant.default, white, hot = true).fill ==
      0x1B4F3D'u32
    check buttonAppearance(cobaltLight, UiVariant.default, white).fill == 0x2563EB'u32
    check buttonAppearance(neutralDark, UiVariant.default, white).fill == 0xF2F2F5'u32
    let outline = buttonAppearance(leafLight, UiVariant.outline, white)
    check outline.fill == 0xFFFFFF'u32
    check outline.border == palette(leafLight).line
    check buttonAppearance(leafLight, UiVariant.outline, white, hot = true).fill ==
      buttonColors(leafLight, hot=true).fill
    let ghost = buttonAppearance(leafLight, UiVariant.ghost, white)
    check ghost.fill == 0xFFFFFF'u32
    check buttonAppearance(leafLight, UiVariant.ghost, white, hot = true).fill ==
      ghostButtonColors(leafLight, 0xFFFFFF, hot=true).fill
    check buttonAppearance(leafLight, UiVariant.secondary, white).fill == 0xEAE8E2'u32
    check buttonAppearance(leafLight, UiVariant.destructive, white).fill ==
      0xAD3939'u32
    # Different families never collapse onto one look-alike control.
    check buttonAppearance(inkLight, UiVariant.default, white).fill !=
      buttonAppearance(leafLight, UiVariant.default, white).fill

  test "disabled stays legible instead of flattening to one grey":
    let white = srgb(1, 1, 1)
    let off = buttonAppearance(leafLight, UiVariant.default, white, disabled = true)
    check off.fill == 0xF9F8F5'u32
    check off.text != off.fill
    check off.text != buttonAppearance(leafLight, UiVariant.default, white).text
    let darkOff = buttonAppearance(cobaltDark, UiVariant.secondary, white,
      disabled = true)
    check darkOff.fill == palette(cobaltDark).panel
    check darkOff.text != darkOff.fill

  test "check, radio and switch share the theme accent":
    let white = srgb(1, 1, 1)
    let box = checkAppearance(leafLight, UiRole.checkbox, white, checked = true)
    check box.fill == 0x24634E'u32
    check box.border == 0x24634E'u32
    check box.mark == 0xFFFFFF'u32
    check box.text == 0x1F2421'u32
    let radio = checkAppearance(leafLight, UiRole.radioGroupItem, white)
    check radio.border == 0x818C86'u32
    check radio.mark == 0x24634E'u32
    let checkedRadio = checkAppearance(leafLight, UiRole.radioGroupItem, white,
      checked = true)
    check checkedRadio.border == 0x24634E'u32
    let offSwitch = checkAppearance(leafLight, UiRole.switch, white)
    check offSwitch.fill != checkAppearance(leafLight, UiRole.switch, white,
      checked = true).fill
    let invalid = checkAppearance(leafLight, UiRole.checkbox, white,
      invalid = true)
    check invalid.border == 0xAD3939'u32
    check checkAppearance(cobaltLight, UiRole.checkbox, white,
      checked = true).fill == 0x2563EB'u32
    expect ValueError:
      discard checkAppearance(leafLight, UiRole.button, white)
    expect ValueError:
      discard checkAppearance(systemTheme, UiRole.checkbox, white)

  test "badge variants resolve from the same palette":
    let white = srgb(1, 1, 1)
    check badgeAppearance(leafLight, UiVariant.default, white).fill == 0x24634E'u32
    check badgeAppearance(leafLight, UiVariant.default, white).text == 0xFFFFFF'u32
    check badgeAppearance(leafLight, UiVariant.secondary, white).fill == 0xEAE8E2'u32
    check badgeAppearance(leafLight, UiVariant.destructive, white).fill == 0xAD3939'u32
    check badgeAppearance(leafLight, UiVariant.link, white).text == 0x24634E'u32
    let outline = badgeAppearance(leafLight, UiVariant.outline, white)
    check outline.fill == 0xFFFFFF'u32
    check outline.border == 0xE9E7E1'u32
    check badgeAppearance(cobaltDark, UiVariant.default, white).fill == 0x4B8BFF'u32

  test "shadcn and gallery keep their exact former appearance maths":
    let white = srgb(1, 1, 1)
    for variant in UiVariant:
      for hot in [false, true]:
        for disabled in [false, true]:
          check buttonAppearance(shadcnLight, variant, white, hot, disabled) ==
            buttonAppearance(UiColorMode.light, variant, white, hot, disabled,
              gallery = false)
          check buttonAppearance(galleryDark, variant, white, hot, disabled) ==
            buttonAppearance(UiColorMode.dark, variant, white, hot, disabled,
              gallery = true)
      check badgeAppearance(shadcnLight, variant, white) ==
        badgeAppearance(UiColorMode.light, variant, white, gallery = false)
      check badgeAppearance(galleryLight, variant, white) ==
        badgeAppearance(UiColorMode.light, variant, white, gallery = true)
    for role in [UiRole.checkbox, UiRole.switch, UiRole.radioGroupItem]:
      check checkAppearance(shadcnDark, role, white, checked = true) ==
        checkAppearance(UiColorMode.dark, role, white, checked = true,
          gallery = false)
      check checkAppearance(galleryLight, role, white, checked = true) ==
        checkAppearance(UiColorMode.light, role, white, checked = true,
          gallery = true)

  test "a system theme never fabricates painted controls":
    let white = srgb(1, 1, 1)
    expect ValueError:
      discard buttonAppearance(systemTheme, UiVariant.default, white)
    expect ValueError:
      discard badgeAppearance(systemTheme, UiVariant.default, white)

suite "win32 capability decoupling":
  test "every modern theme declares the full standard and gallery surface":
    for theme in ModernThemes:
      let caps = win32Capabilities(theme)
      check caps.standardUi == {low(UiRole)..high(UiRole)}
      check caps.scrollAreas == {saVertical}
      check caps.overlays == {overlayDialog, overlayAlertDialog}
      check caps.selects == {sfSingle}
      check caps.popovers == {pfNonModal}
      for control in [cfCheckState, cfStandardVectorButton, cfGalleryImageDecode,
          cfGalleryStructuredInputs, cfGalleryActions, cfGalleryNavigation,
          cfGalleryData, cfGalleryMessages, cfGalleryDocuments, cfGalleryVisuals,
          cfGalleryWorkspace, cfGallerySpeech]:
        check control in caps.controls
      check caps.kindVariants[NodeKind.button] ==
        {variantPrimary, variantSecondary, variantGhost}
      check caps.kindVariants[NodeKind.column] ==
        {variantPrimary, variantSecondary, variantSelected}
      check caps.kindVariants[NodeKind.row] ==
        {variantPrimary, variantSecondary, variantSelected}
      check caps.kindVariants[NodeKind.text] ==
        {variantPrimary, variantSecondary, variantDanger}
      check caps.kindVariants[NodeKind.input] ==
        {variantDanger, variantPrimary, variantGhost}
      check caps.decorations == {}

  test "the classic system theme still declares nothing modern":
    let caps = win32Capabilities(systemTheme)
    check caps.standardUi == {}
    check caps.scrollAreas == {}
    check caps.overlays == {}
    check caps.selects == {}
    check caps.popovers == {}
    check cfCheckState notin caps.controls
    check cfGalleryData notin caps.controls
    check caps.kindVariants[NodeKind.button] == {}
    check caps.variants == {variantDefault}
    check win32Capabilities() == caps
    expect UiError:
      discard checkTypedCapabilities("save", NodeKind.button,
        normalizeProps(standard.button("Save")), caps, strict)

  test "a standard button is accepted by every modern family and refused by none":
    let props = normalizeProps(standard.button("Save"))
    for theme in ModernThemes:
      check checkTypedCapabilities("save", NodeKind.button, props,
        win32Capabilities(theme), strict).len == 0

suite "window-local theme roots":
  test "every modern family switches inside its own window":
    let dark = mounted(1, 0, standard.theme(UiColorMode.dark, standard.input("A")))
    let light = mounted(1, 0, standard.theme(UiColorMode.light, standard.input("B")))
    for theme in ModernFamilies:
      check resolveTheme(tree(dark), theme) == theme.withColorMode(UiColorMode.dark)
      check resolveTheme(tree(light), theme) == theme.withColorMode(UiColorMode.light)
      check resolveTheme(tree(mounted(1, 0, standard.input("C"))), theme) == theme

  test "a system window, a nested root and a competing root are still refused":
    let root = mounted(1, 0, standard.theme(UiColorMode.dark, standard.input("A")))
    let nested = mounted(2, 1, standard.theme(UiColorMode.light, standard.input("B")))
    let other = mounted(3, 0, standard.theme(UiColorMode.light, standard.input("C")))
    expect UiError:
      discard resolveTheme(tree(root), systemTheme)
    expect UiError:
      discard resolveTheme(tree(root, nested), leafLight)
    expect UiError:
      discard resolveTheme(tree(root, other), cobaltDark)
    expect UiError:
      discard resolveTheme(tree(mounted(1, 1, standard.theme(UiColorMode.dark,
        standard.input("D")))), inkLight)
    check resolveTheme(tree(), systemTheme) == systemTheme

suite "frozen native theme ordinals":
  test "all seventeen native theme ordinals stay frozen":
    let ordinals = [
      (systemTheme, 0), (matsuLight, 1), (matsuDark, 2),
      (shadcnLight, 3), (shadcnDark, 4), (workbenchLight, 5),
      (workbenchDark, 6), (galleryLight, 7), (galleryDark, 8),
      (leafLight, 9), (leafDark, 10), (inkLight, 11), (inkDark, 12),
      (neutralLight, 13), (neutralDark, 14), (cobaltLight, 15),
      (cobaltDark, 16)]
    check ordinals.len == ord(high(NativeTheme)) + 1
    check ordinals.len == 17
    check low(NativeTheme) == systemTheme
    check high(NativeTheme) == cobaltDark
    for (theme, ordinal) in ordinals:
      check ord(theme) == ordinal
    check $systemTheme == "systemTheme"
    check $leafLight == "leafLight"
    check $cobaltDark == "cobaltDark"

suite "theme preset contracts":
  test "each preset names exactly one surface and accent pair":
    check surface(ThemePreset.pinePaper) == SurfacePreset.warm
    check accent(ThemePreset.pinePaper) == AccentPreset.pine
    check surface(ThemePreset.graphite) == SurfacePreset.warm
    check accent(ThemePreset.graphite) == AccentPreset.ink
    check surface(ThemePreset.neutral) == SurfacePreset.neutral
    check accent(ThemePreset.neutral) == AccentPreset.ink
    check surface(ThemePreset.cobalt) == SurfacePreset.cool
    check accent(ThemePreset.cobalt) == AccentPreset.blue
    for preset in ThemePreset:
      let spec = ThemeSpec(preset: preset, mode: ThemeMode.dark,
        density: ThemeDensity.compact)
      check spec.preset == preset
      check spec.surface == surface(preset)
      check spec.accent == accent(preset)

  test "surface, accent and density never change the resolved theme":
    for preset in ThemePreset:
      let base = resolveNativeTheme(ThemeSpec(preset: preset,
        mode: ThemeMode.dark, density: ThemeDensity.comfortable))
      for density in ThemeDensity:
        check resolveNativeTheme(ThemeSpec(preset: preset,
          mode: ThemeMode.dark, density: density)) == base

  test "preset x mode is a bijection onto the eight unified themes":
    let expected = [
      (ThemePreset.pinePaper, leafLight, leafDark),
      (ThemePreset.graphite, inkLight, inkDark),
      (ThemePreset.neutral, neutralLight, neutralDark),
      (ThemePreset.cobalt, cobaltLight, cobaltDark)]
    var seen: seq[NativeTheme]
    for (preset, lightTheme, darkTheme) in expected:
      let lightSpec = ThemeSpec(preset: preset, mode: ThemeMode.light,
        density: ThemeDensity.comfortable)
      let darkSpec = ThemeSpec(preset: preset, mode: ThemeMode.dark,
        density: ThemeDensity.comfortable)
      let systemSpec = ThemeSpec(preset: preset, mode: ThemeMode.system,
        density: ThemeDensity.comfortable)
      check resolveNativeTheme(lightSpec) == lightTheme
      check resolveNativeTheme(darkSpec) == darkTheme
      check resolveNativeTheme(systemSpec) == lightTheme
      check resolveNativeTheme(systemSpec, systemDark = true) == darkTheme
      for theme in [lightTheme, darkTheme]:
        check theme.isUnifiedTheme
        check theme notin seen
        seen.add theme
        let back = themeSpec(theme, ThemeDensity.compact)
        check back.preset == preset
        check back.mode == (if theme.isDarkTheme: ThemeMode.dark
          else: ThemeMode.light)
        check back.density == ThemeDensity.compact
        check back.surface == surface(preset)
        check back.accent == accent(preset)
        check resolveNativeTheme(back) == theme
    check seen.len == 8

  test "the named constructors keep their exact defaults":
    check defaultTheme() == pinePaperTheme()
    check defaultTheme().preset == ThemePreset.pinePaper
    check pinePaperTheme(ThemeMode.dark).preset == ThemePreset.pinePaper
    check graphiteTheme(ThemeMode.dark).preset == ThemePreset.graphite
    check neutralTheme(density = ThemeDensity.spacious).preset ==
      ThemePreset.neutral
    check neutralTheme(density = ThemeDensity.spacious).density ==
      ThemeDensity.spacious
    check cobaltTheme(ThemeMode.dark, ThemeDensity.spacious).preset ==
      ThemePreset.cobalt

  test "a non-unified theme refuses to invent a spec":
    for theme in [systemTheme, matsuLight, matsuDark, shadcnLight, shadcnDark,
        workbenchLight, workbenchDark, galleryLight, galleryDark]:
      expect ValueError:
        discard themeSpec(theme)
    check themeSpec(leafDark).mode == ThemeMode.dark
    check themeSpec(cobaltLight).preset == ThemePreset.cobalt

suite "frozen legacy appearance signatures":
  test "the mode-first entry points keep their exact old proc types":
    let buttonFn: LegacyButtonAppearance = buttonAppearance
    let checkFn: LegacyCheckAppearance = checkAppearance
    let badgeFn: LegacyBadgeAppearance = badgeAppearance
    let badge3Fn: LegacyBadgeAppearance3 = badgeAppearance
    let white = srgb(1, 1, 1)
    for variant in UiVariant:
      for hot in [false, true]:
        for disabled in [false, true]:
          check buttonFn(UiColorMode.light, variant, white, hot, disabled) ==
            buttonAppearance(UiColorMode.light, variant, white, hot, disabled,
              gallery = false)
          check buttonFn(UiColorMode.dark, variant, white, hot, disabled) ==
            buttonAppearance(UiColorMode.dark, variant, white, hot, disabled,
              gallery = false)
      check badgeFn(UiColorMode.light, variant, white, false) ==
        badgeAppearance(UiColorMode.light, variant, white, gallery = false)
      check badge3Fn(UiColorMode.light, variant, white) ==
        badgeAppearance(UiColorMode.light, variant, white, gallery = false)
    for role in [UiRole.checkbox, UiRole.switch, UiRole.radioGroupItem]:
      for checked in [false, true]:
        check checkFn(UiColorMode.light, role, white, checked, false, false) ==
          checkAppearance(UiColorMode.light, role, white, checked = checked,
            gallery = false)
        check checkFn(UiColorMode.dark, role, white, checked, false, false) ==
          checkAppearance(UiColorMode.dark, role, white, checked = checked,
            gallery = false)
    # The default arguments are still there for plain five/six-argument calls.
    check buttonFn(UiColorMode.light, UiVariant.default, white, false, false) ==
      buttonAppearance(UiColorMode.light, UiVariant.default, white)
    check checkFn(UiColorMode.light, UiRole.checkbox, white, true, false,
      false) == checkAppearance(UiColorMode.light, UiRole.checkbox, white,
        checked = true)
    # And the gallery overload stays reachable and distinct: it is exactly what
    # the gallery family delegates to, never what the five-argument call means.
    check buttonAppearance(UiColorMode.light, UiVariant.default, white, false,
      false, gallery = true) ==
      buttonAppearance(galleryLight, UiVariant.default, white, false, false)
    check buttonAppearance(UiColorMode.light, UiVariant.default, white, false,
      false, gallery = true) !=
      buttonAppearance(UiColorMode.light, UiVariant.default, white, false,
        false, gallery = false)
