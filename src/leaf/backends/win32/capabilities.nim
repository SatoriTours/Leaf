## Pure Win32 capability table. No Win32 API import: this module compiles and
## is validated on Linux, and only declares what the native backend can honour.
##
## Visible and scrolling overflow are scoped to ordinary page containers. A
## virtual list is a real scrollable viewport child window (T2), so it is
## declared as a supported kind. Plain controls may override the size/weight of their
## backend-selected native fonts (shadcn opts into a CJK-capable sans serif).
## Modern appearance is a capability of the engine, not of one family: every
## theme except the classic system controls declares the same modern surface.
import std/math
import ../../[core, styles, backend, native_theme, overlay_protocol]

const ModernControls = {cfCheckState, cfStandardVectorButton, cfGalleryImageDecode,
  cfGalleryStructuredInputs, cfGalleryActions, cfGalleryNavigation, cfGalleryData,
  cfGalleryMessages, cfGalleryDocuments, cfGalleryVisuals, cfGalleryWorkspace,
  cfGallerySpeech}

func fontPixelHeight*(size: float64, dpi: int): int32 =
  if not (size in 1.0..MaxPlainFontDip): fail("unsupported native font_size")
  let pixels = round(size * float64(dpi) / 96)
  if not (pixels in 1.0..16384.0): fail("native font height outside GDI range")
  -int32(pixels) # negative LOGFONT height requests character height, not cell height

proc win32Capabilities*(theme = systemTheme): BackendCapabilities =
  result = BackendCapabilities(
    kinds: {column, row, text, button, input, checkbox, toggle, progress, tag,
      separator, spinner, virtualList, navigation, canvasHost},
    layouts: {lfGap, lfPadding, lfWidth, lfHeight, lfFlexGrow, lfAlign,
      lfJustify, lfOverflow, lfMinMax, lfFlexShrink},
    alignments: {alignStart, alignEnd, alignCenter, alignStretch},
    justifications: {justifyStart, justifyEnd, justifyCenter, justifyBetween, justifyAround, justifyEvenly},
    overflows: {overflowHidden, overflowVisible}, plainVisibleOnly: true, plainContainerScroll: true, plainNativeFonts: true, plainCheckboxFonts: true, plainNativeColors: true, plainContainerBackground: true,
    decorations: {},
    variants: {variantDefault},
    controls: {cfInputReset, cfInputMultiline})
    # The classic system theme keeps the stock controls and declares nothing
    # modern: no scroll area, overlay, select or popover, and no brand variant.
    # A required modern role is refused instead of approximated.
  if theme != systemTheme:
    # Real native implementations exist for every modern family: the vertical
    # viewport (WS_VSCROLL + content window), the owned modal/scrim window, the
    # owned non-modal select and popover popups, and the standard control faces.
    result.scrollAreas = {saVertical}
    result.overlays = {overlayDialog, overlayAlertDialog}
    result.selects = {sfSingle}
    result.popovers = {pfNonModal}
    result.standardUi = {low(UiRole)..high(UiRole)}
    result.controls = result.controls + ModernControls
    result.kindVariants[NodeKind.button] = {variantPrimary, variantSecondary, variantGhost}
    result.kindVariants[NodeKind.column] = {variantPrimary, variantSecondary, variantSelected}
    result.kindVariants[NodeKind.row] = {variantPrimary, variantSecondary, variantSelected}
    result.kindVariants[NodeKind.text] = {variantPrimary, variantSecondary, variantDanger}
    result.kindVariants[NodeKind.input] = {variantDanger, variantPrimary, variantGhost}
