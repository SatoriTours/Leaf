# Leaf 原生组件画廊 · P1–P8d

使用现有 Leaf Runtime 和 Win32 Host，无 WebView。参考[浏览器视觉基线](../../docs/ui/component-gallery/README.md)，通过四个分类和上一项／下一项浏览稳定目录。P1 提供 Root、Theme、Button、Input、Checkbox、Switch、Label、Form、Avatar、Icon；P2 增加 Textarea、Radio、Toggle、Badge、Tag、Kbd、Alert、GroupBox、DescriptionList、Progress、Skeleton、Spinner、Image 和 Attachment。P3 增加 NumberInput、Slider、Rating、Select、Combobox、Calendar、DatePicker、TimeField、OtpInput 和 ColorPicker；P4 增加 Dialog、Popover、Tooltip、Menu、DropdownButton、Notification、Sheet 和 Command；P5 增加 Accordion、Collapsible、Tabs、Sidebar、Toolbar、StatusBar、Scrollable、Resizable、Settings 和 Stepper；P6 增加 List、Pagination、DataTable、Tree 和 VirtualList；P7 增加 Bubble、Marker、Message、MessageScroller 和 Questionnaire；P8a 增加 TextView、Editor 和 Diff；P8b 增加 Chart 和 Carousel；P8c 增加 Dock 和 GridLayout；P8d 增加 Speech。在 Windows 11 x64 / 96 DPI 已实际运行 70 个页面；Button、Avatar、Label、GroupBox、Badge、Bubble、Message、Tree、DataTable、Dialog、Popover、Sheet、Select、Pagination、Toggle、Radio、Checkbox、Icon、Kbd、Marker、Tag、Image、DescriptionList、Switch、Attachment、Progress、Alert、Rating、NumberInput、DatePicker、TimeField、Calendar、OtpInput、ColorPicker、Slider、Accordion、DropdownButton、Tabs、Menu、Sidebar、Toolbar、Settings、Stepper、StatusBar、Resizable、Tooltip、Notification、TextView、Command、Diff、Chart、MessageScroller、Questionnaire、Carousel、Dock、GridLayout、Root、Textarea、Editor、Theme、Input、Combobox、Form、List、VirtualList、Collapsible、Scrollable 取得限定范围通过。公共快捷入口在 900、590、520 px 实窗下均未裁切；590 px 键盘、520 px 鼠标路径已验证。合计 67/70 限定通过；Skeleton、Spinner、Speech 未签核。上一生产冻结（516c8f95…）的 Linux 共享 runner 实跑 248 套、退出 0（6 项环境跳过）；该冻结的 Windows 仅定点验证，尚无全量结果。历史冻结 g4 的 Windows 61 套均有执行记录、60 套取得通过证据，原版 runner 在已有冷资源门失败。真实 IME、混合 DPI、高对比、五项 PowerShell SDK 环境检查及未经授权的 Speech 实采仍待验证。

后续原生冻结 `1d1d8401…` 用正式 Gallery `cf606752…` 独立验证 Calendar 方向键、Enter 和拒绝，以及 DatePicker 关联回归、OtpInput 和 ColorPicker。该版本仅有定向 Linux／Windows 结果，上一版全量不代表当前版全量。 Command 修复版的生产比较清单 0334ad41…（正式 PE 4b91a5cb…）已独立验证 Command 真实候选 Enter 单提交与回焦，以及 Diff 只读选择、Chart 同数据浅深和明细末项。相同 1,180 个生产／测试路径的正式 Linux runner 实际执行 248/248 套、退出 0（1,841 通过、0 失败、6 平台跳过）；实测清单 08201029… 另纳入当时两份验收文档。此版 Windows 原始 runner 在第 44 套 `test_win32_lists_cold` 退出 1（`core.virtualList` 冷态资源：USER 4 > 3、GDI 10 > 2），此前 43 套通过；第 45–61 套随后独立补跑全部通过。两份记录覆盖 61 套、60 套通过，不等于官方全量通过。

最新 Scrollable 版源／测试清单 `878bb4ba…`（正式 PE `c302813b…`）已完成独立真实 Tab、键盘滚动、UIA 焦点、系统滚动和退役验证；本版 Linux 正式入口已通过：248/248 套实际运行，1,841 项通过、0 项失败、6 项平台跳过；实测清单 `89121fdc…` 的 1,180 个源／测试路径与最终清单一致，另两条为当时的验收文档。本版 Windows 正式 runner 前 43 套通过，第 44 套再次因 `core.virtualList` 冷态资源超限退出 1（USER 4 > 3、GDI 10 > 2）；尾段只编译了第 45 套，前台守卫拒绝后没有继续运行。来宾导出哈希已验，构建后源码复核未生成。

## 从仓库构建

Windows x64，使用 Nim 2.2.6+ 与项目 MinGW 工具链（含 windres）。从仓库根运行：

```powershell
nim c -d:release --out:target/nim/leaf.exe src/leaf_cli.nim
cd examples/component_gallery
..\..\target\nim\leaf.exe build --output target\LeafComponentGallery.exe
.\target\LeafComponentGallery.exe
```

示例使用随项目打包的 catalog.json，不依赖开发机的仓库路径；测试核对它与浏览器组件清单的目录字段一致。Leaf CLI 的 native 构建包含 Common Controls v6／PMv2 manifest。Linux 的编译或静态检查不等于真实 Win32 验收。进度以[原生台账](../../docs/ui/component-gallery/native-coverage.json)为准。

## Android 手机（首批 P1）

在这个示例目录执行 `leaf build --target android`，使用 SDK 的既有离线 JDK、Gradle、Android SDK/NDK 配置。APK 的启动 Activity 挂载同一个 Gallery 组件和共享模型；“上一项／下一项”遍历 P1 十页，未开放 P2–P8。主题切换不重建编辑框；半选复选框由模型决定是否接受请求。APK 构建和离线 Views 测试不等于设备、视觉或实际 IME 验收。

## 在应用中接入

窗口用 `withNativeTheme(galleryLight)` 或 `galleryDark` 显式选用画廊主题。以下是最小受控组合：EDIT 和复选框发出变更请求，模型接受后重新传入值；三态在未开启接受时保持原模型状态。取消主动递增 `resetToken` 恢复已保存值；不要在每次键入时递增它。

```nim
import std/[options, unicode]
import leaf
import leaf/ui as standard
import leaf/ui/gallery
import leaf/ui/avatar as avatars
import leaf/ui/icons as icons

type Draft = object
  value, saved: string
  reset: uint64
  enabled, acceptMixed, invalid: bool
  mixed: CheckState

let Example = defineComponent[int, State[Draft]]("GalleryApiExample",
  proc(ctx: MountContext, p: int): State[Draft] =
    ctx.state(Draft(mixed: CheckState.mixed)),
  proc(ctx: ComponentContext, p: int, state: State[Draft]): UiDescription =
    let m = ctx.value(state)
    proc onEdit(edit: proc(d: var Draft, e: Event)): Callback =
      result = proc(e: Event) =
        discard state.update(proc(previous: Draft): Draft =
          result = previous
          edit(result, e))
    let submit = onEdit(proc(d: var Draft, e: Event) =
      d.invalid = d.value.len == 0 or unicode.isSpace(d.value)
      if not d.invalid: d.saved = d.value)
    let cancel = onEdit(proc(d: var Draft, e: Event) =
      d.value = d.saved
      d.invalid = false
      inc d.reset)
    host(standard.theme(standard.UiColorMode.light, column(@[
      standard.field(@[
        standard.label("项目名称"),
        gallery.input(m.value, key = "name", resetToken = m.reset,
          invalid = m.invalid, onSubmit = submit,
          onChange = onEdit(proc(d: var Draft, e: Event) = d.value = e.value)),
        standard.fieldError(if m.invalid: "名称不能为空。" else: "")
      ]),
      standard.checkbox("通知", m.enabled,
        onChange = onEdit(proc(d: var Draft, e: Event) = d.enabled = e.checked)),
      standard.switch("接受三态请求", m.acceptMixed,
        onChange = onEdit(proc(d: var Draft, e: Event) = d.acceptMixed = e.checked)),
      standard.checkbox("标记", m.mixed,
        onChange = onEdit(proc(d: var Draft, e: Event) =
          if d.acceptMixed and e.checkState.isSome: d.mixed = e.checkState.get)),
      gallery.button("提交", submit, icon = icons.ButtonIcon.plus),
      gallery.button("取消", cancel, variant = standard.UiVariant.outline),
      avatars.avatar("林知远"),
      icons.icon(icons.ButtonIcon.person, "人员")
    ]), key = "gallery-root")))

let application = app(component(Example, 0), title = "组件接入示例", width = 560, height = 520)
  .withNativeTheme(galleryLight)
when defined(windows):
  quit run(application)
```

Root 是已有应用的唯一窗口根，不是另一个运行时。Form 由 Field、Label、Input 和操作按钮组合，只处理本地校验/回调；无网络或存储。Avatar 显示缩写或矢量回退，原生名称保留完整姓名；P2 的 `avatarImage` 接收显式提供的 PNG、JPEG 或 BMP 字节。解码失败，或裁切、合成失败后能恢复 DC 时，仍使用缩写或默认人像。Icon 只接受项目现有矢量枚举与非空白可访问名称。示例的 Windows 真窗与 UIA 验收尚未完成。

## P2 公共构造与边界

| 能力 | 使用方式 |
| --- | --- |
| Textarea / Radio | `leaf/ui.textarea` 传入模型文本和 `onChange`；`radioGroup` 传入已接受值及选项，禁用选项不会成为请求。 |
| Toggle / Badge / Tag / Kbd | `leaf/ui/gallery.toggle` 收到布尔请求后由模型决定是否接受；`leaf/ui.badge` 用于计数或状态，`gallery.tag` 用于分类，`ui.kbd` 不绑定快捷键。 |
| Alert / GroupBox / DescriptionList | `ui.alert` 接标题和说明并复用原生 live provider；`gallery.groupBox` 保留原生组标题；`gallery.descriptionList` 接收 `(term, value)`，每对内的文本独立换行。 |
| Progress / Skeleton / Spinner | `ui.progress(0..100)` 为确定进度；`gallery.indeterminateProgress` 是不显示百分比的受管滑动轨。Skeleton、Spinner 与不确定轨仅在对应页面需要加载时挂载，不另建计时服务。 |
| Image / Avatar 图片 | `leaf/ui/gallery_image.image(bytes, label, ...)` 与 `avatar.avatarImage(name, bytes, ...)` 接收调用方提供的 PNG/JPEG/BMP 字节；`readImageFile(file)` 从已打开的本地文件当前位置有界读取，不打开、不关闭，也不解释路径或 URL。Image 支持 contain/cover；Avatar 使用圆形 cover。 |
| Attachment | `gallery.attachment` 接收名称、元数据和存在状态。`onRemove`、`onRestore` 必须成对提供（受控移除／恢复），或成对省略（只读，无动作按钮）；不支持只提供移除。可恢复模式下，保持父级和 key 稳定，两态沿用同一个启用动作及 Tab 位置。状态由调用方接受，不删除磁盘文件、不上传下载。 |

Win32 Gallery 用系统 WIC 解码静态 PNG/JPEG/BMP：编码输入 ≤8 MiB，源长边 ≤10,000 像素且总像素 ≤32,000,000；按控件的物理尺寸、以输出长边 ≤1024 像素及 ≤4 MiB 限制归一化。预乘透明像素与背景合成。不自动应用 EXIF 方向、不支持动画；未声明原生解码能力的后端拒绝带图片源的控件。解码或可恢复的裁切、合成失败时，Image 显示文字，Avatar 恢复姓名缩写／默认人像；完整头像名称不变。若无法取得、保存或恢复绘制 DC，Win32 Host 上报错误，不承诺画出回退，也不自动重试。Windows 链接、实际解码和真窗效果仍待现场验证。

`preview.png` 与 `preview.bmp` 是原生示例的本地山景资源，不是冻结设计图。

## P3 结构化输入

| 组件 | 使用合同 |
| --- | --- |
| NumberInput | `structured_input.numberInput(label, draft, DecimalRange(...), accepted, ...)`：草稿和已接受值独立。整数单位按 `digits` 缩放，严格验证范围和格点，接受空值；例如 `digits: 2, step: 25` 每步 0.25。Enter 提交，方向 ↑／↓ 调一步，Ctrl+Home/End 跳边界；普通 Home/End 仍移动插入点。 |
| Slider / Rating | Slider 为 stock Trackbar，受控整数 `Event.value`，min/max 都须在格点上；`readOnly=true` 保留 Tab 和可访问值，拒绝键鼠、滚轮或 RangeValue 写入，但显示模型更新。Rating 用五个原生 Radio 绘制空心／实心矢量星（0 未选），标题只读“n 星”；方向和 Space 改评分。Rating 只读是展示模式，与禁用一样不进入 Tab。 |
| Select / Combobox | `ui.select` 是单选；`structured_input.combobox` 是可编辑单选，accepted key、查询、开关独立；传 `showAll` 可临时展示全部候选。文本进行 Unicode 大小写处理，空结果是不可选行；↑／↓ 打开或移动候选；弹层打开时 Home/End、Enter、Esc 操作候选。关闭后 Home/End 回到普通编辑，IME 留给 EDIT。不提供多选，也不将任意文本当选项。 |
| Calendar / DatePicker | `temporal_input.calendar`/ `datePicker` 使用 `CivilDate` 与 `DateLimits`。可见月份取自受控光标日；方向键按日／周，PageUp/Down 按月，Home/End 在周内；范围端点包含，禁用日期不可选。月按钮／PageUp/Down 仅进入相邻的可选月份；目标日不可用时取该月最近可选日期（同距按前进方向），整月无可选日期时不移动。DatePicker 支持直接输入 `YYYY-MM-DD`、原生弹层、Esc 无提交关闭及清除。 |
| TimeField | `temporal_input.timeField` 值是午夜以来秒数；默认 ASCII `HH:mm`，可改为 `HH:mm:ss`。支持 Enter、清空、↑／↓ 和 Ctrl+Home/End，步进夹在当天边界，未转换时区或 locale。`readOnly=true` 仍能聚焦、选择和复制，不接受草稿、提交或步进。 |
| OtpInput | `format_input.otpInput` 默认 6、范围 1–12 位；一个原生 EDIT 承担选择、退格、粘贴、方向键和前导零，另有分段进度预览。非 ASCII 或超长不截断；`onChange` 返回接受与否，仅新值被接受且到齐时调用 `onComplete`。支持只读、禁用和错误提示，不内置验证码验证。 |
| ColorPicker | `format_input.colorPicker` 接受 sRGB `#RRGGBB` 或 `#RRGGBBAA`；四条原生通道滑条、透明棋盘预览、应用与取消。取消由调用方恢复草稿，不自动采屏或联网。 |

数值输入的可复用示例（值用百分之一单位，不用浮点）：

```nim
import std/options
import leaf/core
import leaf/ui/[structured_input, temporal_input]

let price = DecimalRange(minimum: 0, maximum: 500, step: 25, digits: 2)
let input = numberInput("金额", "1.25", price, some(125), key = "price",
  onCommit = proc(request: Option[int]) = discard)
doAssert input.key == "price"
let reported = slider("缩放比例", 0, 100, 5, 65, key = "scale", readOnly = true)
let reminder = timeField("提醒时间", "09:30", some(34200), readOnly = true)
doAssert not reported.disabled and not reminder.disabled
```

## P4 弹层与本地命令

| 组件 | 公共使用合同 |
| --- | --- |
| Dialog / Popover | `leaf/ui.dialog` 是模态；调用者拥有 `open`，关闭请求不等于关闭。非模态用 `leaf/ui.popover`，以 trigger 锚定，支持关闭按钮、Esc、外点及焦点归还。 |
| Tooltip | `gallery_actions.tooltip(label, help)` 使用一个可聚焦说明按钮和系统提示窗。指针稳定悬停约 350 ms 或焦点进入后出现；离开、失焦、Esc 或销毁时关闭，不抢焦点。HelpText 与按钮关联，不支持禁用触发者。 |
| Menu / DropdownButton | `gallery_actions.menu` / `dropdownButton` 走 Windows 系统命令菜单，不是 Select。平面菜单无勾选或子菜单；独立主操作另接回调，菜单返回后复检 HWND、owner、焦点层和动作快照，只请求当前启用的稳定 ID；若任一身份已失效则取消。键位、系统边界和菜单辅助技术以原生呈现为准。 |
| Notification | `gallery_actions.notifications` 至多 6 项，提供稳定 ID、非零 generation、带原因的关闭回调和一个可用焦点回退键。超时 0（仅手动）或 250–60000 ms；手动和到期竞争同一个未结算请求；首个领取即停表。拒绝后可以再次手动请求，不重启定时；替换要用新代。超时不夺走别处焦点；被移除动作还持焦且无新目标时尝试回到回退键。仅在本窗播报。 |
| Sheet | `leaf/ui.sheet` 是 owner 右缘的固定请求宽度抽屉，与模态栈、遮罩、焦点和内容滚动共用，窄窗缩窄。不提供左边缘、拖拽或宽度调节操作。 |
| Command | `gallery_actions.command` 的 EDIT 搜索标签或分组；最多 64 条候选使用独立垂直视口，默认 160 DIP，可设 72–224 DIP，窄窗按可见高度裁切。方向键、Home/End 和 Tab 走原生焦点显露；在 EDIT 中保留普通 Home/End 的光标行为，Ctrl+Home/End 跳首末候选。Enter、Esc 可操作，查询改变时归顶。空结果和禁用候选不可执行；仅发稳定 ID，应用明确处理，不执行 shell 或网络。 |

```nim
import leaf/core
import leaf/ui/gallery_actions

let request: ActionRequest = proc(id: string) = doAssert id == "save"
let save = menu("草稿操作",
  [ActionItem(id: "save", label: "保存草稿")], request, key = "draft-actions")
doAssert save.key == "draft-actions"
let palette = command("查找动作", "", [ActionItem(id: "save", label: "保存草稿")],
  nil, request, key = "command", viewportHeight = 144)
doAssert palette.key == "command"
```

## P5 导航与布局

以下构造均在 `leaf/ui/gallery_navigation`；选择值、草稿和业务接受由调用方持有。

| 组件 | 合同 |
| --- | --- |
| Accordion / Collapsible | Accordion 单开可全关，Collapsible 为独立受控布尔。Space 或 Enter 切换，← 收起／→ 展开；禁用时不请求。折叠卸载正文，焦点在正文时回触发者；正文草稿放模型。 |
| Tabs | stock Win32 TabControl，一个 Tab 停靠；方向和 Home/End 只移动候选，Space/Enter 或点击请求选择。禁用项标记不可用并跳过，重复 ID 或已删除选中值拒绝；可显式传空选中。只挂载已接受页，未选页不保留 HWND/Undo，模型草稿和已选页主题切换保持。 |
| Sidebar / Toolbar | Sidebar 按组复用受控单选，↑/↓ 移焦，Space 选择。Toolbar 保留同一组原生按钮与开关。通常至少 72×34 DIP，窄窗自动换行，不足 72 DIP 时一项占满该行；超过 126 DIP 高度用内置纵向视口（不要再包一层 ScrollArea）。←/→、Home/End、Tab 跳过禁用并滚到焦点。长名称显示可省略，无溢出菜单或全局快捷键。 |
| StatusBar / Scrollable | StatusBar 左、中、右各一槽，截断过长可视标签而不重叠，状态名保留全文。Scrollable 复用可聚焦、具名的纵向视口和原生滚动条；横向/两轴、嵌套 ScrollArea 明确拒绝。 |
| Resizable | 水平两栏，分隔柄鼠标捕获、松开请求，Esc/丢捕获取消。方向键每次 25 千分点，Home/End 跳范围；RangeValue 报受控偏好百分比的千分单位。两侧最小尺寸用 DIP；不足时按最小值权重分配，不叠放。拒绝保持原布局。 |
| Settings / Stepper | Settings 含 Sidebar、真实字段、独立应用／取消／恢复回调，可显示验证错误；不隐式持久化。Stepper 按稳定步骤 ID，回走、前进和直接点击共享准入；前进要求目标之前的每一步均已完成，禁用步骤不自动视为完成。`allowJump=false` 只允许相邻前进；`true` 允许直接去更后面的启用项，但不能绕过验证。回走允许到任意启用项。 |

```nim
import leaf/core
import leaf/ui/gallery_navigation

let model = SplitSpec(ratio: 420, minimum: 250, maximum: 750, leftMin: 90, rightMin: 100)
let wanted: SplitRequest = proc(value: int) = doAssert value in 250..750
let split = resizable("导航分隔条", core.ui(NodeKind.text, text = "导航"),
  core.ui(NodeKind.text, text = "正文"), model, wanted, key = "workspace")
doAssert split.key == "workspace"
let tools = toolbar("文档操作", [ToolAction(id: "restore", label: "恢复")],
  proc(id: string, pressed: bool) = discard)
doAssert tools.children.len == 1 # 持久的原生滚动内容
```

## P6 数据组件

公共入口为 `leaf/ui/gallery_data`，业务模型接受或拒绝请求，再渲染已接受状态。不会自动联网或写盘。

- **List**：带滚动条的 stock ListView，支持单选或只激活（`selectRows=false`，无多选）。使用稳定行 ID、固定一或两列，空列表保持空；Enter/双击激活，方向和 Home/End 跳过禁用项。文本由系统裁切，禁用项带「不可用」名称说明。List 可直接物化最多 4,096 项；固定行高的大数据应使用 VirtualList。
- **Pagination**：模型页号从 0 开始，输入／可见页码从 1 开始。40 DIP 控件高、12 DIP 间隔；提供首末、前后、邻近三个页码和 Enter 输入跳页。当前页是原生选中状态。启用可键入跳页时，把 `jumpDraft` 和 `onJumpChange` 连接到调用者的 Runtime 草稿（DataTable 同名参数会转发）；输入时只更新草稿，Enter 才发原有 `PageRequest`，拒绝不能改页。总量 0–10 亿、每页 1–256；负页或非法大小拒绝，总数缩小时 `pageWindow` 返回夹在范围内的有效页（空集页号为 0、页数为 0）。
- **DataTable**：stock ListView 的详细信息视图（真实表头、对齐的单元格、状态图标）。点击原生列头排序；也提供可 Tab 的排序按钮。表头上方「选择当前页」是原生三态复选框；跳过禁用行、空页不可全选，跨页保留仍存在的稳定 ID。修改过滤／删除时用 `acceptedSelection` 清理被移除及禁用 ID。先排序再按页切片。表头与排序按钮都通过 `onSort` 提交一个 `TableSortChange`，内含新的 `order`（同列翻转、新列升序）和首页 `page=0`。调用者一次接受或拒绝两项，无独立翻页回调，也不清跨页选择。删除列或取消其排序能力时，先清除引用该列的已接受排序；传入失效排序列会被拒绝。整数是有符号十进制 64 位（溢出拒绝）；文本按 UTF-8 字典顺序，`""` 缺值排在末尾（不受升降序影响），相等保留传入顺序。拒绝重复 ID、未知排序列及不等长单元格；上限 4,096 行、16 列、512 KiB 单元格/ID 数据。
- **Tree**：stock SysTreeView32，支持稳定 ID、启禁、展开或折叠、选中和层级键盘导航；折叠保留业务选中 ID 但不会把隐藏项假报为可见原生 caret。树接受任意输入顺序，验证父键、循环、重复和深度（最多 32 层、4,096 节点）。`leaf`、`loaded`（可空）、`unloaded`、`loading`、`failed` 不混用；展开/重试请求交给调用者。调用者使用每个 owner 不复用的令牌，在写回前确认 owner 仍有效、`acceptsTreeResult` 成立。Gallery 手动推进本地成功、失败和重试，没有后台下载。
- **VirtualList**：`virtualRows` 使用已有 viewport／row_pool，初始只提供 10,000 个稳定 ID，不构建 10,000 行。Builder 应只读、可重入并返回符合标准列表约束的行（无嵌套虚拟列表或弹层；不可依赖 HWND 或构建次数）。示例行高 34 DIP（允许 24–256 DIP），视口固定 60–1,200 DIP。选中状态以 ID 留在业务模型；旧行事件不跟随回收句柄。首尾使用新的非零 `jumpSerial` 请求，仍走同一原生列表滚动权威。Linux 无头用例量的是 CPU、峰值 RSS 和实际物化数，不是 Windows 帧率。

```nim
import leaf/core
import leaf/ui/gallery_data

let columns = [DataColumn(id: "size", label: "KB", numeric: true, sortable: true)]
let entries = [DataRow(id: "asset", cells: @["18"])]
let range = pageWindow(entries.len, 3, 0)
var accepted = TableSortChange(order: SortOrder(), page: range.page)
let report = dataTable("设计资产", columns, entries, accepted.order, 3, accepted.page,
  [], proc(action: DataGesture, id: string) = discard,
  proc(proposal: TableSortChange) = accepted = proposal,
  proc(page: int) = accepted.page = page,
  proc(checked: bool) = discard)
# 接受后用 accepted.order 和 accepted.page 重新渲染；拒绝时保持 accepted 不变。
doAssert report.key == "report"
```

真实 Grid/Table UIA 模式、控件名称及禁用描述由目标 Windows 的系统代理呈现，尚未现场核验（没有自造 UIA 树）。表头保留系统绘制；数据区应用 Gallery 调色板。Windows C 编译、链接、运行、实际 HWND 数/延迟、键鼠、DPI、资源与既有场景复验均不能以本地运行或 C 生成代替。

## P7 消息与问卷

- **Bubble / Message / Marker**：`leaf/ui/gallery_messages`。`bubble` 只显示纯文本和方向，`message` 接收 `MessageEntry`（稳定 ID、作者、调用方提供的时间、方向、状态、正文）；出站靠右，入站靠左。作者／时间／状态是原生文本，不盖在正文上。长中文、换行或长单词沿共享 GDI 行规划换行；空白以「空消息」显示，不执行标记、URL 或脚本。每条正文最多 8 KiB；`marker` 显示有限矢量和含状态的原生文字，不把字符当控件。
- **MessageScroller**：复用原生 ScrollArea（不嵌套），设置 96–960 DIP 高度，默认 224；短消息最小 40 DIP，正文可增长，操作间隔 12 DIP。直接测量当前有界历史（≤256 条、合计≤256 KiB），并不物化整个聊天数据库或用估计行高定位。更新前距尾部 ≤24 DIP 且焦点不在消息视口或其正文内，才自动追尾；视口外 EDIT 可保持焦点、选区和 Undo，仍随近尾追加滚动。其他情况保留当前首个可见消息 ID 和行内 DIP 偏移。删除锚点时先找旧顺序随后存续项，再找前项；混合更新只计最后一个存续 ID 之后的尾部新增。截断/删除未读会移除它，清空清除未读与位置，空转有视作初始数据而非新消息。
- **MessageScroller 控制**：接受显式回尾时发布新的非零 `tailSerial`；按钮不自行滚动。去重 `onUnread` 提供实际未读数，按钮名仅在状态变化时更新，不抢焦点。可选历史回调接收 `beforeId` 和递增 generation 的回执；每个 owner 复用一个 `MessageHistoryGate`。同批只领取一次，待结算禁用。调用者用 `gate.settleHistory(model.history, receipt, accept=...)` 并发布更新后的状态：接受进入 loading；拒绝保留 ready/failed 和消息、位置，只确认已用代次，之后点击才领新代次。成功结算后才可开始加载；结果应用前须以 `gate.acceptsHistory(history, generation)` 核对并结束 loading（成功/失败/耗尽）。Owner 卸载时 `gate.closeHistoryGate()`，旧结果和回执不再有效。示例可拒绝、模拟失败、重试和成功，不起后台任务。
- **Questionnaire**：`leaf/ui/gallery_questionnaire` 支持最多 32 题（64 KiB schema），单行文本、单选、多选；每题可选项最多 16 个。稳定 ID 与带类型答案，不接受重复、未知、禁用选项或错误类型。Unicode 空白不满足必填，文本默认最多 256 个 Unicode 标量（可设 1–2,048），单个草稿硬限制 8 KiB；可选格式为 ASCII 非负十进制整数（有符号 64 位非负范围）。前进重新验证全部前置；回看编辑保留后续草稿，不引入条件分支或自动清除。下一步和 Enter 共用验证，EDIT 合成期间不提交。最终请求携带按 schema 顺序的答案快照；每个 owner 的 `QuestionnaireGate` 对一个非零递增提交令牌最多分发一次。拒绝不清稿，需要重试时显式接受新令牌；取消和重置是调用者处理的独立请求。`disabled=true` 禁用原生答案控件及所有导航/提交/取消/重置；`readOnly=true` 只允许前后翻看，不经前置校验，保留草稿和错误。只读文本是原生可 Tab 的 readonly EDIT（可选择复制，不接受输入或 Enter 提交）；单选和复选以禁用的原生控件显示已有答案，不进 Tab 顺序。无 `onRequest` 时只读显示当前题，连导航也禁用。禁止写入时不消耗提交令牌。未执行 IME、UIA 和 DPI 的真窗验收。

```nim
import leaf/core
import leaf/ui/[gallery_messages, gallery_questionnaire]

let row = message(MessageEntry(id: "notice", author: "林知远",
  timestamp: "10:24", body: "清单已更新。"))
doAssert row.key == "notice"

let gate = newQuestionnaireGate() # 在组件实例挂载时创建并复用
let schema = [Question(id: "reviewer", label: "称呼", required: true)]
var accepted = QuestionnaireState()
let form = questionnaire("反馈", schema, accepted, 1, gate,
  proc(request: QuestionChange) =
    if request.action in {QuestionAction.edit, QuestionAction.navigate, QuestionAction.invalid}:
      accepted = request.state
    elif request.action == QuestionAction.submit:
      doAssert request.state.answers[0].id == "reviewer")
doAssert form.key == "questionnaire"
let viewOnly = questionnaire("反馈", schema, accepted, 0, nil, nil, readOnly = true)
doAssert viewOnly.key == "questionnaire"

let historyGate = newMessageHistoryGate()
var history = MessageHistory()
let log = messageScroller("样例消息", [], 0, 0, nil, nil, history, historyGate,
  proc(receipt: MessageHistoryRequest) =
    # 受控应用要发布 history（即使拒绝）；接受时才开始本地加载。
    discard historyGate.settleHistory(history, receipt, accept = false))
doAssert log.key == "messages"
```

## P8a 可选取的原生文档

`leaf/ui/gallery_documents` 使用系统 Msftedit RichEdit；Win32 共享 Runtime 负责事件／结算，旧 Notes 阅读控件及 Input/Edit 不变。不依赖 WebView、第三方编辑器或文件读写。Node 的正文/选区使用 LF 和 UTF-16 半开区间，区间不能拆开代理对；正文接受 CRLF、CR 或 LF，统一为 LF。

- **TextView** 默认纯文本，支持选取、系统复制和可见宽度换行。显式 `markdown=true` 才处理受限标题、段落、无序列表（有序标记直接可见）、引用、空／JSON 围栏、行内粗体／斜体／代码与链接。不是完整 CommonMark：不解析嵌套行内标记、图片、表格、HTML 或转义扩展；未支持和未闭合内容保留字面量。跳过识别用的前导 Unicode 空白和 BOM 后，若以 `{\rtf`（ASCII 大小写不敏感）和数字开头，整份 RTF 来源按字面显示：保留原前导、LF 规范化后的全文及换行，不产生 Markdown 格式或链接。HTML、脚本与 RTF 不执行，不加载 OLE 或外部媒体。单击链接、或将选区定位到链接内按 Ctrl+Enter，只在已接受文档的全文和格式（含目标）与实际显示、HWND 文本一致时回调目标；更换显示后不投递旧点击。允许无认证的 ASCII 主机 HTTP(S) 和简明 ASCII mailto 地址；危险协议、控制符、混淆转义、坏链接不生成动作。
- **Editor** 默认纯文本；显式 JSON 提供词法上色、配对括号的折叠区间；字符串内括号不参与折叠，不是格式校验器或 LSP。输入、受控拒绝、可选受控选区、原生只读／禁用、系统 Undo/Redo（Ctrl+Z/Y）使用同一个 HWND。行号跟原生第一可见行和坐标；编辑器不自动折行，用水平滚动。折叠用 RichEdit 隐藏整段内部行，不删除底本文本；格式更新在 IME 合成时延后，在 TOM 暂停撤销记录下应用，并保持选区和视口。`resetToken` 增长是唯一显式清空旧 Undo 的模型操作；普通外部文字替换进入原生 Undo。折叠键是当前 JSON 开括号的 UTF-16 偏移，修改正文后调用者应重新分析并核对、或清除旧键。 `literalSearch` 支持前后、不循环，缺省区分大小写，选择忽略时只折叠 ASCII；只找可见区间，与折叠重叠不匹配。复制仍走系统原生选区；程序传入的有效底本区间不会为搜索自动展开。粘贴仅 Unicode 文本。
- **Diff** 从任意合法 old/new 计算有界逐行 LCS，统一流含真实旧／新行号、增删与上下文语义和颜色。空文件不造行；换行标准化后相同即全上下文；末尾换行变化是真实增删并标注。滚动和选择复制复用只读 RichEdit；不执行补丁。文本各 ≤128 KiB/4,096 行，格式 ≤8,192 段，JSON 结构深度 ≤64，Diff 剩余中段最多 1,500,000 LCS 格，输出 ≤512 KiB。超限返回明确错误，不截断或假造 diff；仅 JSON 词法深度/格式分析超限且没有要求折叠时，Editor 保留纯文字可编辑并显示原因。

```nim
import std/options
import leaf/core
import leaf/ui/gallery_documents

let reader = textView("说明", "# 标题\n**中文**",
  markdown = true, onLink = proc(url: string) = discard)
let changed = diff("主题对比", "半径 10\n", "半径 6\n")
let code = editor("theme.json", "{\n  \"radius\": 6\n}", proc(edit: EditorChange) = discard,
  language = EditorLanguage.json, selection = some(TextRange(first: 0, last: 0)))
doAssert reader.key == "text-view" and changed.key == "diff" and code.key == "editor"
```

系统 DLL、C 桥、真实 UIA、剪贴板、输入法、DPI、折叠时原生行号与撤销细节的实窗验收仍待进行；Windows 目标语义检查和生成 C 不能替代编译、链接和运行。

## P8b 图表与轮播

`leaf/ui/gallery_visuals` 使用原 Canvas 和原生控件，不取远程数据、不预渲染图片。

- **Chart**：支持折线、柱、面积、饼和单系列开高低收（OHLC）蜡烛。稳定类别和系列键最大 60 UTF-8 字节；类别最多 128、系列最多 6、总槽最多 512。标签标明单位和系列；横轴/扇区短编号对应原生明细行，长中文不挤进图形刻度。时间可全无或全部严格递增，类别/系列键和名称不可重复。缺值单独声明（折线/面积断开、柱不画，同时明细区分缺值与零）；饼拒负值、全零显示无可绘制数据；蜡烛图的实际报价必须是合法 OHLC，缺值跳过；全缺值显示无可绘制数据，实心/空心区分下跌/上升。可接受的非零幅度 1e-300..1e300，拒 NaN/Inf。归一化后才算跨域、零基线、刻度和比例；比视域小得无法分辨的可见差异仍以原有数值在明细中表示。真实扇区、柱和曲线图，无点击/Tab 命中。系统高对比使用同数据生成对比帧；浅/深 Gallery 对外图例与明细同步。Canvas 保持设计比例缩放，窄窗用原生换行和可读数值明细。无切换回调时直接显示原生明细。
- **Carousel**：至多 32 个唯一 `CarouselSlide(id,label,content:Node)`。只挂载已接受 stable key；删除当前键时按声明顺序展示首项，空列表显示空态，未静默修改业务 key。以按钮及当前页附近三枚指示器请求选择；导航按钮持焦时 ←/→/Home/End 可导航，不接管子 EDIT/IME。选择拒绝保留旧页和焦点；已撤销页不留在 Tab/UIA 树，业务草稿由调用者保存，不声称跨页保留原 HWND/Undo。`disabled` 只禁用轮播导航与计时，不改变活动子树自身的交互状态。
- **自动播放**默认关闭，须由模型接受 `start` 后设置 `playing=true`，间隔 500–60,000 ms。焦点进轮播、鼠标悬停、owner 不可见/失活、模态阻断、禁用及无后续页（非循环末页、0/1 页）时没有周期唤醒。临时条件解除后按完整间隔重新计时；显式暂停须在模型中设为 false，不会因离开焦点而自动再次开始。原生单周期计时使用单调时钟与唯一 timer ID，只有需要计时时才创建独立的隐藏子 HWND。停止计时失败时先使旧请求失效，再销毁该计时 HWND，不销毁业务内容或 EDIT；销毁也失败则保留租约，并报告首错和清理错误。同批手动意图可替换未送达的自动意图，其余同代请求在结算前合并阻断。拒绝后可重试；重排、选中和间隔变化撤销旧绑定，不补发积压。自动播放不移动焦点、不连续播报。切页/销毁通过既有所有者释放定时器和控件。

```nim
import leaf/core
import leaf/ui as ui
import leaf/ui/gallery_visuals

let figure = chart(ChartData(title: "请求量", unit: "次", kind: ChartKind.bar,
  categories: @[ChartCategory(id: "mon", label: "周一")],
  series: @[ChartSeries(id: "visits", label: "只读浏览",
    values: @[ChartDatum(kind: DatumKind.scalar, value: 12)])]))
var active = "draft"
let album = carousel("本地场景", [
  CarouselSlide(id: "draft", label: "草稿", content: ui.input("保留在调用者模型里")),
  CarouselSlide(id: "preview", label: "说明", content: ui.fieldDescription("原生文字"))],
  active, proc(intent: CarouselIntent) =
    if intent.target != "": active = intent.target)
doAssert figure.key == "chart" and album.key == "carousel"
```

Windows 实际五类视觉、DPI、高对比、UIA 读值、真实定时器、焦点、悬停和资源回收待合规场地验收；离线几何、Windows 目标语义与生成 C 不等于原生编译/链接/运行。

## P8c 停靠与网格布局

`leaf/ui/gallery_workspace` 接收稳定 `WorkspacePanel`（ID、名称、原生内容、最小尺寸、锁定状态）、完整 `WorkspaceLayout` 和 `WorkspaceRequest`。回调同时收到动作、基布局及完整新布局；只有调用者接受后才改变位置。拒绝、冲突、Esc、捕获丢失、失活、几何或模型代次变化均不会提交半个布局。拖动中的状态行显示目标/比例/碰撞，不改 accepted 几何。

- **Dock**：在本工作区拖标题到目标的边缘分割、到中部并入标签组；点击标题切换。分隔柄支持鼠标、方向键（每次 25 千分点）、Home/End 与原生 RangeValue。标题旁的「布局操作」菜单提供键盘停靠，不截获子 EDIT/IME 键。
- **GridLayout**：按行列和跨距安置面板；拖标题移动，拖加号柄调整以左上角为锚的行列跨度。也可在两个柄上用方向键或从菜单选择。目标与其他面板重叠就拒绝，不覆盖、交换或推挤。
- **身份与约束**：每个业务体与标题、菜单、柄是同一父下的稳定键。移动只调整几何；Dock 非活动内容置为原生隐藏，不参与 Tab，不卸载，恢复原子树。锁定阻止直接移动/缩放，仍可切换 Dock 标签；有锁定面板的分支不能调整分隔，合法的其他布局变化仍可间接改变可用尺寸。间距 0–24 DIP，最多 8 面板、8×8 轨道、15 个 Dock 节点、分割深度 8；静态内容共 512 节点、相对深度 20，虚拟化仍由已有控件管理。正常空间按最小尺寸和余量分配；窄/短窗比例压缩，既有窗口区域裁剪，无自动重排覆盖。
- **隐藏面板输入**：入队和分发都核已接受的所有面板祖先。已退场面板的旧按钮、键盘、菜单和 Canvas 请求不能在重新显示后补发；若调用者拒绝切换，原可见面板照常交互。隐藏不会重置编辑器或撤销栈；仍须清理已观察到的原生 IME 结束和未接受的编辑。已修改的未接受内容走受控值拒绝结算，不能当作可撤销的已接受编辑。
- **布局往返**：`encodeWorkspace` / `decodeWorkspace` 是 8 KiB 内的确定性版本 1 JSON 布局值，只保存稳定键、比例、槽位和活动标签。未知版本/键、重复、重叠、非法整数、共享或成环树均拒绝；没有 HWND、文本、闭包、隐式文件、网络或跨窗口拖放。调用者决定是否接受解析结果。

```nim
import leaf/core
import leaf/ui as ui
import leaf/ui/gallery_workspace

let panels = [
  WorkspacePanel(id: "draft", label: "草稿", content: ui.input("我的本地草稿")),
  WorkspacePanel(id: "guide", label: "说明", content: ui.fieldDescription("原生工作区"))]
let schema = [
  PanelSpec(id: "draft", minWidth: 140, minHeight: 100),
  PanelSpec(id: "guide", minWidth: 140, minHeight: 100)]
var accepted = WorkspaceLayout(dock: @[
  DockNode(tabs: @["draft", "guide"], active: "draft")])
let widget = dock("工作区", panels, accepted, proc(change: WorkspaceChange) =
  if change.base == accepted: accepted = change.layout)
doAssert widget.key == "dock"
doAssert decodeWorkspace(encodeWorkspace(accepted), schema) == accepted
let gridModel = WorkspaceLayout(kind: WorkspaceKind.grid, rows: 1, cols: 2, gap: 8,
  cells: @[GridSlot(id: "draft", rowSpan: 1, colSpan: 1),
           GridSlot(id: "guide", col: 1, rowSpan: 1, colSpan: 1)])
doAssert gridLayout("网格", panels, gridModel, nil).key == "grid-layout"
```

原生样例含标准 EDIT 和 RichEdit Editor。Windows 回归源码核 HWND/父级、选区、Undo、捕获取消、DPI 变化、隐藏焦点和嵌套 Carousel 停表；这些现场行为尚未执行验证。

## P8d 本地语音转写

`leaf/ui/gallery_speech.speech` 由现有 Win32 Host 驱动 Windows **进程内 Desktop SAPI**，不接管共享识别器。默认样例和 README 无引擎固定配置，不能采集；没有假音量、固定结果、隐式网络、文件写入、账户或自动安装。

- **部署前置**：只有 `en-US`（`MS-1033-80-DESK`）或 `zh-CN`（`MS-2052-80-DESK`）的精确 HKLM Desktop token 可用，不扫描、自动选或回退。部署者须先核实际解析到的 COM 实现（进程位数、实际类注册）和本地语言资源，确认其离线运行，再交给调用者固定 CLSID 并显式启用 `SpeechConfig`。token、Vendor、语言和 CLSID 的一致性检查**不是离线认证**；缺任何前置就应保持关闭。Leaf 不修改 OS 权限/注册配置。
- **两步许可**：真实设备只在用户按「允许麦克风」以后再主动按「开始识别」时尝试打开。准备阶段只核引擎元数据与系统默认录音设备枚举，绝不创建音频输入。应用许可不等于 Windows 隐私权限。只有 SAPI 返回真实流启动事件才显示正在监听；引擎/语言缺失、设备不可用、权限拒绝、忙和 COM 错误可见，并保留 HRESULT。
- **关闭与结果**：「停止」只交付请求入口已有的有界最终结果，不等待未来语音；「取消」丢未交付结果，不清调用者已接受的文本。失活、隐藏（含 Dock）、撤回、禁用和卸载关闭输入；复显不重开。状态和结果带会话代次；回调是业务接收方，拒绝转写不影响停表或关设备。置信级别可选，只转发引擎实际提供的等级，不推算百分比；语言是明确选择的引擎语言，不是自动语种识别。
- **关闭未确认**：撤销新采集和旧通知后，只有识别器确认停止，且音频明确返回关闭成功或明确报告 `SPAS_CLOSED`，才释放输入及 COM 配额。若缺少确认，显示「设备关闭未确认」，不给出仍在录音或已停止的结论。原 Host 保留此租约；换组件也不能重新打开。在所属 Host 可点「重试关闭设备」；卸载或显式关闭 Host 各尝试一次，失败保留入口，不加自动重试计时器。正式 Gallery 和手动入口使用同一个启动包装：Host 关闭遇到未确认的设备租约时，在原线程保留 Host/Runtime，停用原界面，只显示独立原生「重试清理」按钮。可用 Tab 定位，再按下并松开空格，也可点击或通过当前按钮的辅助技术 Invoke。Enter、关闭、Alt+F4、WM_QUIT 和旧控件请求不会授权重试。每次失败后换新按钮身份和授权代次，清理前即消费令牌；鼠标/键盘仅使用原始目标与生成时钟，不把预排消息重新解释为新操作。失败继续等，不恢复业务消息；确认 Host 释放后才释放 Runtime 并退出。呈现或消息基础设施失败至多切换一次独立备用呈现，协议相同；若仍无可用入口，错误继续携带原 owner，不宣称设备已关或界面仍可用。不会关闭其他应用或重置系统音频服务。就地清理确认后须重新允许并再次主动开始。
- **上限**：30 秒、每批 16 事实、每会话 128 个源事件，单条最多 2,048 UTF-16 单元且 8 KiB UTF-8。超限结束资源，不截断后假装完整。音频和转写不自动落盘，也不进日志/遥测。OS/COM 调用的实际延迟要在现场验收；没有等待认完或周期性轮询的辅助线程。

```nim
import leaf/core
import leaf/ui/gallery_speech

# Deliberately unconfigured: never creates an audio input.
let view = speech("本地语音转写", SpeechConfig())
doAssert view.key == "speech"
```

当前候选**未纳入** `tests/windows/manual/speech_live_opt_in.nim`，也没有默认 Windows P8d 实采入口或 `test_win32_gallery_p8d.nim`；Windows SAPI 的默认 runner/无输入边界仍以上述行为为准，真实 Windows 授权、引擎、设备和实采未验证。不要从本页推断存在手动采集脚本。

Linux GTK 的离线语音是**默认关闭的显式 opt-in**：默认 GTK 构建不导入/链接 libpulse，也不提供可用语音入口；只有部署者提供已审本地 Vosk 模型、libvosk、GTK4 与 libpulse 头/库，并显式使用 `-d:leafGtk4 -d:leafOfflineSpeechOptIn -d:leafPulseCapture` 才编译该路径。宿主/launcher 通过 `LEAF_OFFLINE_SPEECH_LIBRARY`、`LEAF_OFFLINE_SPEECH_MODEL`、`LEAF_OFFLINE_SPEECH_SERVER`、`LEAF_OFFLINE_SPEECH_SOURCE`、`LEAF_OFFLINE_SPEECH_LOCALE` 和 `LEAF_OFFLINE_SPEECH_APPROVED=1` 给出精确绝对路径、单个显式 Unix Pulse endpoint/source 与 `en-US`/`zh-CN` 选择；模型必须已审本地，不扫描/自动选默认麦克风，不存在云端回退。默认不保证系统权限或默认麦克风可用；实际采集仍须运行时许可和开始两步，Linux 是否可采集依赖宿主音频权限。

该段只涉及 Vosk 与显式音频源。Nim SDK 的最小私有开发测试编译为：

```sh
nim c -d:leafGtk4 -d:leafOfflineSpeechOptIn -d:leafPulseCapture --path:src examples/component_gallery/main.nim
```

它明确不是 SDK pack 的 shipping 门；候选 Android ABI 不声称语音已支持。音频、模型与具体宿主路径不得加入 Git。

## 复验入口

- Button 对照正常、次要、危险、禁用、加载和轻量图标。只接受可用按钮的点击。
- Input／Label／Form：Tab 或点击标签，输入中文、使用选区和 Undo；切换浅深后保持当前 EDIT；提交空值显示错误，输入草稿后切页返回仍在；取消恢复已保存值。
- Checkbox：初始半选，默认拒绝变更；开启「接受三态变更」后用鼠标、Space 或 UIA 检查三态请求。Switch 始终二态。
- 浅深、常规与窄窗核验 Root、头像文字／矢量 fallback 和图标；最后正常关窗并核资源释放。
