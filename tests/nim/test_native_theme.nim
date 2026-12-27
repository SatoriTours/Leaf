import std/unittest
import leaf/[native_theme, core]

suite "native theme tokens and compatibility":
  test "desktop applications default to Neutral with explicit theme overrides":
    let app = Application(title: "Legacy", width: 640, height: 480)
    check app.nativeTheme == shadcnLight
    check app.withNativeTheme(systemTheme).nativeTheme == systemTheme
    let themed = app.withNativeTheme(matsuDark)
    check themed.nativeTheme == matsuDark
    check app.nativeTheme == shadcnLight
    check themed.title == app.title
    check themed.width == app.width

  test "latest light and dark semantic colors are independent":
    let light = palette(matsuLight)
    let dark = palette(matsuDark)
    check light.surface == 0xffffff'u32
    check light.canvas == 0xeef1ef'u32
    check light.accent == 0x23634d'u32
    check dark.surface == 0x1c211e'u32
    check dark.ink == 0xedf2ee'u32
    check dark.accent == 0x9dd5b5'u32
    check dark.onAccent == 0x142b1e'u32

  test "system appearance and high contrast never force brand colors":
    check not themeEnabled(systemTheme, false)
    check not themeEnabled(matsuDark, true)
    check themeEnabled(matsuLight, false)
    expect ValueError:
      discard palette(systemTheme)

  test "button state uses hierarchy rather than different sizes":
    let p = palette(matsuLight)
    let primary = buttonColors(matsuLight, primary=true)
    let secondary = buttonColors(matsuLight)
    check primary.fill == p.accent
    check primary.text == p.onAccent
    check secondary.fill == p.surface
    check secondary.text == p.ink
    check buttonColors(matsuLight, primary=true, hot=true).fill == p.accentHover
    check buttonColors(matsuLight, primary=true, disabled=true).fill == p.panel
    check buttonColors(matsuLight, disabled=true).text == p.muted

  test "workbench remains opt-in and uses neutral selected and ghost surfaces":
    for theme in [workbenchLight, workbenchDark]:
      let p = palette(theme)
      check p.ink != p.canvas
      check p.canvas != p.panel
      check p.accentSoft != p.canvas
      check ghostButtonColors(theme, p.canvas).fill == p.canvas
      check ghostButtonColors(theme, p.panel, hot=true).fill == p.accentSoft
      check ghostButtonColors(theme, p.panel, hot=true, disabled=true).fill == p.panel
      check not themeEnabled(theme, true)
    check not workbenchLight.isDarkTheme
    check workbenchDark.isDarkTheme
    check not workbenchLight.isShadcn
    check Application().nativeTheme == shadcnLight

  test "ghost controls distinguish hover and press on a selected workbench surface":
    for theme in [workbenchLight, workbenchDark]:
      let selected = palette(theme).accentSoft
      let idle = ghostButtonColors(theme, selected)
      let hover = ghostButtonColors(theme, selected, hot=true)
      check idle.fill == selected
      check hover.fill != selected
      check hover.border == hover.fill
      let pressed = ghostButtonColors(theme, selected, hot=true, pressed=true)
      check pressed.fill != idle.fill
      check pressed.fill != hover.fill
      check ghostButtonColors(theme, selected, pressed=true, disabled=true).fill == selected
      check ghostButtonColors(theme, selected, hot=true, disabled=true).fill == selected
    let legacySelected = palette(matsuDark).accentSoft
    check ghostButtonColors(matsuDark, legacySelected, hot=true).fill == legacySelected
    check ghostButtonColors(matsuDark, legacySelected, pressed=true).fill == legacySelected

  test "Pine Paper distinguishes pressing from hover without overriding disabled":
    for theme in [leafLight, leafDark]:
      let p = theme.palette
      for primary in [false, true]:
        let idle = buttonColors(theme, primary)
        let hover = buttonColors(theme, primary, hot=true)
        let down = buttonColors(theme, primary, pressed=true)
        check idle.fill != hover.fill
        check down.fill notin [idle.fill, hover.fill]
        check buttonColors(theme, primary, hot=true, pressed=true) == down
        check buttonColors(theme, primary, hot=true, pressed=true, disabled=true) ==
          buttonColors(theme, primary, disabled=true)
      let selected = ghostButtonColors(theme, p.accentSoft)
      check selected.text != ghostButtonColors(theme, p.panel).text
      check ghostButtonColors(theme, p.panel, hot=true).fill != selected.fill
      check ghostButtonColors(theme, p.accentSoft, disabled=true).text == p.muted

  test "Neutral actions retain fine borders and distinguish press, hover and disabled":
    for theme in [shadcnLight, shadcnDark]:
      let p = theme.palette
      check p.panel != p.accentSoft
      check theme.buttonColors(hot=true).border == p.controlLine
      for primary in [false, true]:
        let hover = theme.buttonColors(primary, hot=true)
        let pressed = theme.buttonColors(primary, pressed=true)
        check hover.fill != pressed.fill
        check hover.fill != theme.buttonColors(primary).fill
      check theme.ghostButtonColors(p.accentSoft, hot=true).fill != p.accentSoft
      check theme.ghostButtonColors(p.surface, hot=true, disabled=true).fill == p.surface
      check not themeEnabled(theme, true)

  test "approved compact dimensions stay in DIP":
    check NativeButtonWidth == 96.0
    check NativeButtonHeight == 32.0
    check NativeButtonRadius == 5.0
    check NativeInputHeight == 40.0
    check NativeActionGap == 8.0

  test "RGB tokens convert to the Win32 COLORREF byte order":
    check colorRef(0x23634d'u32) == 0x4d6323'u32
    check colorRef(0xffffff'u32) == 0xffffff'u32
    check colorRef(0'u32) == 0'u32
