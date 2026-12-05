import std/[options, tables, unittest]
import leaf/[core, native_theme, styles, backend]
import leaf/ui as ui
import leaf/ui/[gallery, gallery_tokens, theme]
import leaf/backends/win32/capabilities

suite "gallery theme":
  test "CSS colors and opt-in sizing preserve old theme defaults":
    check ord(workbenchDark) == 6
    check not galleryDark.isShadcn and galleryDark.isDarkTheme
    check rgb24(galleryPalette(UiColorMode.light)[UiColorToken.primary]) == 0x245de7
    check galleryDark.palette.canvas == 0x141920
    check galleryLight.palette.controlLine == 0xc3cddd
    check workbenchDark.palette.canvas == 0x202020
    check controlHeight(UiSize.normal) == 36
    check normalizeProps(ui.button("旧")).layout.height.get.value == 36
    check normalizeProps(gallery.button("画廊")).layout.height.get.value == 34
    check normalizeProps(gallery.input("")).layout.height.get.value == 34
    let compact = normalizeProps(gallery.button("关闭", size=UiSize.iconSm, icon=ButtonIcon.close))
    check compact.layout.height.get.value == 28
    check compact.layout.width.get.value == 28
  test "mode is family scoped and every modern theme declares the full surface":
    let dark = ui.theme(UiColorMode.dark, gallery.input(""))
    let entity = MountedEntity(handle:NodeHandle(1), parent:NoHandle,
      kind:dark.kind, props:normalizeProps(dark))
    check resolveTheme({entity.handle: entity}.toTable, galleryLight) == galleryDark
    check resolveTheme({entity.handle: entity}.toTable, shadcnLight) == shadcnDark
    expect UiError:
      discard checkTypedCapabilities("gallery", dark.kind, entity.props, win32Capabilities(systemTheme), strict)
    check UiRole.theme in win32Capabilities(galleryDark).standardUi
    check UiRole.select in win32Capabilities(galleryLight).standardUi
    check UiRole.dialog in win32Capabilities(galleryLight).standardUi
    check UiRole.alertDialog in win32Capabilities(galleryLight).standardUi
    check UiRole.alertDialog notin win32Capabilities(systemTheme).standardUi
