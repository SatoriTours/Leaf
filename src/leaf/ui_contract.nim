## Required, platform-neutral standard-component semantics. No Node or OS state.
import std/options
from ./ui/tokens import UiColorMode
import ./[image_protocol, structured_input_protocol, gallery_action_protocol]
import ./[gallery_navigation_protocol,gallery_data_protocol,gallery_message_protocol,gallery_document_protocol]
import ./[gallery_chart_protocol,gallery_carousel_protocol,gallery_workspace_protocol]
import ./gallery_speech_protocol
export gallery_workspace_protocol, gallery_speech_protocol
export gallery_message_protocol, gallery_document_protocol, gallery_chart_protocol, gallery_carousel_protocol
export gallery_data_protocol
export gallery_action_protocol, gallery_navigation_protocol
export structured_input_protocol
export image_protocol
export UiColorMode

type
  UiRole* {.pure.} = enum
    button, input, card, cardHeader, cardTitle, cardDescription, cardContent, cardFooter,
    textarea, label, field, fieldDescription, fieldError, checkbox, switch, theme, badge, separator,
    empty, emptyHeader, emptyTitle, emptyDescription, emptyContent, progress, kbd, kbdGroup, skeleton, buttonGroup, inputGroup, inputGroupAddon, inputGroupText,
    spinner, alert, alertTitle, alertDescription,
    dialog, dialogHeader, dialogTitle, dialogDescription, dialogContent, dialogFooter, dialogClose,
    alertDialog, alertDialogCancel, alertDialogAction,
    select, selectTrigger, selectContent, selectItem,
    popover, popoverTrigger, popoverContent, popoverClose,
    scrollArea, scrollAreaContent, radioGroup, radioGroupItem, galleryAvatar, galleryIcon,
    galleryToggle, galleryTag, galleryGroupBox, galleryImage, galleryIndeterminateProgress, gallerySlider, galleryCalendar,
    galleryMenuTrigger, galleryTooltip, galleryCommand, galleryCommandItem, galleryToastClose,
    galleryDisclosure, galleryDisclosureTrigger, galleryTabStrip, galleryTabPanel,
    galleryToolbar, galleryStatusBar, gallerySplit, galleryDivider, galleryStepperRail, galleryData, galleryVirtualViewport, galleryBubble, galleryMessage, galleryQuestionnaire, galleryDocument, galleryDocumentGutter, galleryChartCanvas, galleryCarousel, galleryWorkspace, galleryWorkspacePanel, galleryWorkspaceDivider, galleryWorkspaceStatus, gallerySpeech, gallerySpeechStatus, galleryOfflineSpeech, galleryOfflineSpeechStatus
      ## Appended roles keep every earlier ordinal stable (wire compatibility).
  UiVariant* {.pure.} = enum default, destructive, outline, secondary, ghost, link
  UiSize* {.pure.} = enum normal, xs, sm, lg, icon, iconXs, iconSm, iconLg
  RatingMark* {.pure.} = enum none, outline, filled
  StandardUiProps* = object
    role*: UiRole
    variant*: UiVariant
    size*: UiSize
    invalid*, loading*: bool
    colorMode*: Option[UiColorMode]
    opacityPermille*: Option[int]
    angleDegrees*: Option[int]
    bitmap*: Option[GalleryBitmap]
    imageSource*: Option[GalleryImageSource]
    imageFit*: ImageFit
    editKeys*: StructuredKeys
    calendarDay*: string
    readOnly*: bool
    ratingMark*: RatingMark
    actions*: seq[ActionItem]
    tooltip*: string
    toast*: Option[ToastTimer]
    slider*: Option[tuple[range:DecimalRange,value:int]]
    navItems*: seq[NavigationChoice]
    selectedId*: string
    split*: Option[SplitSpec]
    data*: Option[GalleryData]
    chart*: Option[ChartData]
    carousel*: Option[CarouselInfo]
    carouselButton*: Option[CarouselButton]
    workspace*: Option[WorkspaceMeta]
    workspacePiece*: Option[WorkspacePiece]
    workspaceRatio*: int
    speech*: Option[SpeechConfig]
    speechAction*: Option[SpeechAction]
    offlineSpeechAction*: Option[SpeechAction]
    document*: Option[DocumentProps]
    messageId*: string
    messageTail*: Option[uint64]
    historyGeneration*: Option[uint64]
    dataJump*: tuple[serial:uint64,last:bool]
    toolbarCount*: int ## Positive only on the bounded Toolbar ScrollArea.
    galleryScrollable*: bool ## Internal marker on the named Gallery viewport.

const UiGroupRoles* = {UiRole.buttonGroup, UiRole.inputGroup, UiRole.inputGroupAddon, UiRole.alert, UiRole.galleryGroupBox,UiRole.galleryTabPanel,UiRole.galleryToolbar}

const UiAnimatedRoles* = {UiRole.skeleton,UiRole.spinner,UiRole.galleryIndeterminateProgress}
const UiLiveRoles* = {UiRole.alert,UiRole.spinner,UiRole.galleryIndeterminateProgress,UiRole.galleryStatusBar}

proc controlHeight*(size: UiSize): float64 =
  case size
  of UiSize.xs, UiSize.iconXs: 24
  of UiSize.sm, UiSize.iconSm: 32
  of UiSize.lg, UiSize.iconLg: 40
  else: 36

proc galleryControlHeight*(size: UiSize): float64 =
  case size
  of UiSize.normal, UiSize.icon: 34.0
  of UiSize.iconSm: 28.0
  else: controlHeight(size)

proc horizontalInset*(size: UiSize): float64 =
  case size
  of UiSize.xs: 8
  of UiSize.sm: 12
  of UiSize.lg: 24
  of UiSize.icon, UiSize.iconXs, UiSize.iconSm, UiSize.iconLg: 0
  else: 16

proc iconOnly*(size: UiSize): bool =
  size in {UiSize.icon, UiSize.iconXs, UiSize.iconSm, UiSize.iconLg}

type UiCheckMetrics* = object
  width*, height*, thumb*, radius*: float64

proc checkMetrics*(role: UiRole, size = UiSize.normal): UiCheckMetrics =
  ## Glyph dimensions, not the caption-inclusive native hit target.
  case role
  of UiRole.checkbox:
    if size != UiSize.normal: raise newException(ValueError,"unsupported checkbox size")
    UiCheckMetrics(width:16,height:16,radius:4)
  of UiRole.switch:
    case size
    of UiSize.normal: UiCheckMetrics(width:32,height:18.4,thumb:16,radius:9.2)
    of UiSize.sm: UiCheckMetrics(width:24,height:14,thumb:12,radius:7)
    else: raise newException(ValueError,"unsupported switch size")
  of UiRole.radioGroupItem:
    if size != UiSize.normal: raise newException(ValueError,"unsupported radio size")
    # A real circle: radius is half the glyph, not the checkbox corner radius.
    UiCheckMetrics(width:16,height:16,radius:8)
  else: raise newException(ValueError,"not a check role")
