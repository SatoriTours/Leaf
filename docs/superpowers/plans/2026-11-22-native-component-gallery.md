# 七十项原生组件开发计划

> **状态：用户已批准 P0–P8 的全部原生组件开发；当前执行 P2，接续 P3→P8 不重复询问批准。Windows 现场验收仍阻塞，不缩减原生开发目标；无提交／推送授权。**
> For agentic workers: 执行时按已批准切片使用 executing-plans；实现和独立验收遵守项目角色分工。不要把本计划理解为提交、推送、创建分支或工作空间的授权。

**Goal:** 将已认可的 70 项浏览器展示逐批落地为可复用、可测试的 Windows 原生组件，并持续维护展示与能力文档。

**Architecture:** 沿用 Nim Node／managed Runtime／typed Host／Win32 架构，优先复用已有标准组件和弹层、虚拟列表能力。新视觉显式选择、不覆盖既有主题；复杂能力分子项目交付，不引入浏览器作为原生实现的替代品。

**Tech Stack:** Nim 2.2.6+、现有 Win32／GDI／UIA 适配、项目指定 MinGW 和 Common Controls v6／PMv2 构建路径；HTML/CSS/JS 仅为设计参考及文档展示。

**Spec:** [已认可的组件画廊](../../ui/component-gallery/README.md)、[70 项清单](../../ui/component-gallery/manifest.json)、该目录当前 HTML/CSS/JS。原三张 v4 图冻结，不随组件实现覆盖。

## 1. 计划范围与依据

- 本计划编制时源码 HEAD：`2bd4cc3`，包含共享 workbench 主题和 Notes 阅读视图。工作区还有未提交文档等成果，不重置、不收编；实施前记录届时 HEAD 和关联差异。
- 已验收浏览器快照：`gallery-compact-controls.sha256` 摘要 `fcdf82f0cf90103192e8725c82c5caef7272e4965ab3bd44ed4b05b87e8dff73`。归档及自检见画廊 README。
- 70 项目标不等于 70 项从零重写，也不等于现在已有 70 项原生能力。
- 这是完整分期路线图 + 首批执行清单；P2–P8 各阶段开始前再形成该子系统的接口细化和测试用例，不现在虚构 70 项未经验证的 API 签名。
- 当前按 Windows x64 优先安排。Android、Linux、macOS 不在本轮实现目标；不支持的能力明确拒绝，不静默降级。
- 最新原生证据来源：[Notes 实窗说明](../../screenshots/leaf-notes-theme-20261122/README.md)，Windows 11 x64、96 DPI／100%，主窗1184×776、窄窗600×776；仅代表页通过，不代表70项。150%/200%、混屏、真实中文IME、高对比、完整UIA/读屏、触摸和完整UAX29均未覆盖。
- **已知交付阻塞**：最终HEAD `2bd4cc3` 的runtime/database/model/release通过，但Windows全量在既有冷启动资源门失败（USER 5>3、GDI 10>2），直接父`8bd6920`官方CI同样失败，后续套件未全部执行。不能称基线全绿，也不能推断新改动不影响资源。按独立故障记录跟踪，不自动扩大旧根因调查、不放宽阈值或跳过；若该门仍失败，不可宣布最终完整交付。
- 本轮不估计固定日历工期。先用 P1 的实际开发、原生验收及返工成本校准后续节奏，不能以网页组件数量推算原生工作量。

## 2. 已核实的复用点

| 代码入口 | 已有内容 | 必须补齐或复验 |
| --- | --- | --- |
| `src/leaf/ui.nim`、`ui_contract.nim` | Button/Input/Textarea/Label、布尔 Checkbox/Switch、RadioGroup、Badge、Progress、Kbd、Alert、Dialog/Select/Popover/ScrollArea 等构造与契约 | 只有子集；不把所有变体、状态或新视觉视为已完成 |
| `src/leaf/ui/{tokens,appearance,theme}.nim` | 标准 Neutral 调色、尺寸及窗口主题解析 | 新画廊蓝色调色与尺寸不能直接替换 Neutral；现有主题解析限定 shadcn |
| `src/leaf/native_theme.nim` | system、matsu、shadcn、workbench 主题 | 保持既有默认及 Notes 外观；新增显式选择的画廊主题 |
| `overlay_protocol.nim`、`select_protocol.nim`、`popover_protocol.nim`及 Win32 对应 host | 模态／锚定弹层、受控状态和焦点恢复基础 | 键盘、嵌套、屏幕边缘、销毁及新主题下的行为 |
| `list_protocol.nim`、`backends/win32/{list_host,row_pool}.nim` | 虚拟列表与有界物化基础 | 表格、树、跨页选择、消息追尾等产品语义 |
| `src/leaf/reading.nim`、`reading_wrap.nim`、`backends/win32/reading_text.nim` | 新 Notes 只读排版能力 | 不是任意 Markdown/HTML 或完整编辑器，P8 评估复用 |
| `examples/ui_showcase/catalog.nim`、`catalog_view.nim` | 现有标准目录及状态示例 | 保留原目录回归，新画廊另建入口；不是覆盖旧账户页 |
| `tests/nim/test_ui_*.nim`、`tests/windows/test_win32_ui.nim`等 | 契约、状态和 Win32 回归 | 原有测试不能代替新主题、新组件和实际入口验收 |

未在上述入口找到同名标准组件的项目，在阶段表中安排新增或组合实现；这不是对整个仓库的“完全不存在”断言。

## 3. 全局约束与拟采用的方案

1. **独立主题，保留旧界面。** 建议追加 `galleryLight/galleryDark` 显式主题，不改 system/matsu/shadcn/workbench 的默认行为或枚举旧序号。用户已批准这一主题隔离方向；具体接入接口在 P0 门内固定。
2. **先解决统一尺寸，再铺组件。** 标准 UI 当前 normal 为 36 DIP，画廊默认 34 CSS px；P0 必须明确新主题的度量传递，不直接把全局 `controlHeight` 改成 34。
3. **兼容现有 API。** 现有 `ui.button/input/checkbox` 等签名与默认语义不变。首选复用原 Node 角色和 Host 协议，必要时增加画廊专用的薄构造适配；禁止另造状态运行时或把业务闭包放进协议。新增接口、默认尺寸和能力拒绝在 P0 固定后才开写。
4. **逻辑单位是 DIP。** 用真实 Windows 字体和测量保持视觉比例，不把 CSS 像素硬当物理像素。正常、悬停、按下、焦点、禁用、错误、加载分别有明确定义。
5. **原生交互优先。** 编辑输入保留真实 EDIT 的 IME、撤销、选区与键盘语义；自绘只承担必要外观，不能用截图或绘制文字冒充控件。
6. **层级和资源沿用原机制。** prepare/apply/accept、受控回调、失败恢复、关闭清理和 UIA 不可跳过。严格模式对未实现必需能力明确拒绝。
7. **没有默认网络和权限副作用。** 附件不自动上传，Speech 不自动录音，TextView 不执行 HTML 脚本，Command 不默认执行系统命令。
8. **首批锁定设计细节。** 参照当前画廊 14px 正文字号、6px 小圆角、34px 普通按钮；附件删除按钮 28×28、图标 14；消息／分页列表约 38–40 行高、操作间距 12。头像和按钮双向居中，复选框真实形状，数字输入三独立区域。最终原生数值通过 DIP／字体测量验证，不做全局密度替换。
9. **设计稿不是运行能力批准。** 现有 12 个模拟项逐项升级为真实原生行为，或明确保留“未实现／模拟”；不能把状态文字变化当功能实现。70 是目录，不是完工计数。

## 4. 分期与全部 70 项覆盖

下表是唯一的阶段分配，每项只计算一次。相关基础能力可以早于组件最终交付，例如 P4 的内部菜单焦点管理不等于 P5 的完整导航已交付。

| 阶段 | 数量 | 组件 | 可验收成果 |
| --- | ---: | --- | --- |
| P0 基线与接入准备 | 0 | 环境、主题／度量接入、能力台账 | 固定 P1 接口和尺寸方案；可用的 Windows 构建、真实桌面和证据链 |
| P1 第一批原生样板 | 10 | Root、Theme、Button、Input、Checkbox、Switch、Label、Form、Avatar、Icon | 独立原生画廊可运行；浅深切换；基础输入与状态、图标和姓名头像对齐 |
| P2 基础展示与状态 | 14 | Textarea、Radio、Badge、Tag、Kbd、Alert、Progress、Skeleton、Spinner、Toggle、GroupBox、DescriptionList、Image、Attachment | 输入展示、标签角标、加载反馈、图像与附件完整组合 |
| P3 结构化输入 | 10 | NumberInput、Slider、Rating、Select、Combobox、Calendar、DatePicker、TimeField、OtpInput、ColorPicker | 数值、日期时间、选择／搜索、验证码外观与本地输入交互 |
| P4 弹层与命令 | 8 | Dialog、Popover、Tooltip、Menu、DropdownButton、Notification、Sheet、Command | 统一打开／关闭／锚定／键盘／焦点恢复，不发生层级错乱 |
| P5 导航与布局 | 10 | Accordion、Collapsible、Tabs、Sidebar、Toolbar、StatusBar、Scrollable、Resizable、Settings、Stepper | 可调整、有导航与滚动的桌面工作台；设置页结构可复用 |
| P6 数据组件 | 5 | List、Pagination、DataTable、Tree、VirtualList | 真实分页、排序、选择、层级与有界虚拟化 |
| P7 消息与流程 | 5 | Bubble、Marker、Message、MessageScroller、Questionnaire | 消息排列、历史阅读与追尾、问卷流程与受控状态 |
| P8 复杂专项 | 8 | TextView、Editor、Diff、Chart、Carousel、Dock、GridLayout、Speech | 分专项完成原生语义，不以浏览器模拟项作为验收结果 |
| **合计** | **70** | 四类原目录 31／12／13／14 全覆盖 | 只有达到该组件验收合同才计为通过 |

**依赖顺序：** P0 → P1 → P2 → P3 → P4 → P5 → P6 → P7；P8 的 TextView/Editor/Diff、Chart/Carousel、Dock/GridLayout、Speech 分别立小规格，依赖相应输入、布局、数据基础。不默认多写端并行修改 Host／主题／索引。

**切片粒度：** 一个阶段可按下列能力组交付，不要求一次写完十几个组件；每个切片必须形成可运行的完整功能，而不是先批量空壳。一个实现负责人连续实现、自测和普通修复，独立验收端只读核验，不按文件换人。

## 5. P0：开工前的执行清单

### P0-A 固定基线与能力台账
- [ ] 记录当前源码 HEAD、未提交变更、设计清单和文件哈希；核对并行任务单写边界，不改它们。
- [ ] 在 `docs/ui/component-gallery/native-coverage.json` 新建独立原生能力台账：`id, phase, nativeStatus, api, example, tests, evidence, limitations`。id 对应现有 manifest 的70唯一项；nativeStatus 仅允许 planned/in-progress/blocked/passed-scoped。
- [ ] 已有实现填复用入口及实际已测限制；不得直接按浏览器的“互动”标签置为原生通过。
- [ ] 以 `tests/nim/test_native_gallery_catalog.nim` 检查70项唯一性、阶段分配和不存在无证据通过项。新原生台账不能改浏览器分类或冻结图。

### P0-B 固定主题／尺寸接入设计
- [ ] 定点检查 `ui.nim` 的硬编码尺寸、`ui_contract.controlHeight`、`ui/appearance.nim` 的 Neutral 调色调用、`ui/theme.nim` 的 shadcn 限制、Win32 能力门和绘制／测量路径。
- [ ] 在同一计划追加简短决策：新主题如何传入颜色和度量，默认34/28图标按钮如何只作用新画廊；旧调用36 DIP保持不变。
- [ ] 给出 P1 的确定接口和消费点，再实施：推荐新增纯函数 `galleryPalette*(mode: UiColorMode): UiPalette` 于 `src/leaf/ui/gallery_tokens.nim`；现有 neutralPalette 不改。新 NativeTheme 选择映射须同时覆盖运行期模式切换。
- [ ] 如需薄构造适配，仅在 `src/leaf/ui/gallery.nim` 中复用已有角色，不复制受控状态／协议；是否采用及导出签名必须在此门固定。若发现需要修改现有 API 默认值或另引渲染依赖，回主控决定，不静默扩大。

#### P0-B 执行决策

- `galleryPalette*(mode: UiColorMode): UiPalette` 是纯设计令牌；`NativeTheme` 尾部追加 `galleryLight/galleryDark`，`isShadcn` 不扩义。窗口根仍用 `ui.theme`，`resolveTheme` 保留初始主题族；Win32 同族刷新原 HWND、不重建 EDIT。Win32 画廊只声明本轮使用的标准角色，不沿用 shadcn 弹层/滚动能力。
- `galleryControlHeight*(size: UiSize): float64` 给 `normal/icon` 34 DIP、`iconSm` 28 DIP；其余继承原尺寸。薄适配 `gallery.button(label, onClick, key, variant, size, disabled, loading, icon)`、`gallery.input(value, onChange, key, placeholder, onSubmit, disabled, invalid, resetToken)` 复用标准构造，仅改自身尺寸和必要图标属性；Win32 使用共同度量。旧构造仍为 36 DIP，Notes workbench 继续既有绘制。
- `ui.checkbox(label, state: CheckState, onChange, key, disabled, invalid)` 与旧布尔重载并存。类型化状态跨归一化、Win32 BUTTON、事件和受控编辑结算；三态按 Win32 原生 Off→On→Indeterminate→Off 请求，接受权留在模型。Switch 不接受三态。旧布尔和输入结算语义保留。
- `ui/icons.icon(glyph: ButtonIcon, label: string, key = "")` 与 `ui/avatar.avatar(name: string, key = "")` 为非交互 typed STATIC；共用有限 16×16 GDI 矢量路径、在固定盒内中心绘制，不进行文件读取或联网。Form 是 Leaf 的 field/label/input/button 组合与页面模型，不加新 runtime 或后端。

接线路径（本轮实际变更）：

| 入口与不变量 | 消费链及关联文件 |
| --- | --- |
| `galleryPalette` 把已验收 CSS 映射为 RGB 令牌；枚举前 7 项原序号不变 | `native_theme.nim` 的 `uiPalette` / `palette` → `ui/appearance.nim` 的 Button/Check 配色、Win32 `skin.nim` 的窗口、输入、焦点和矢量；`ui/theme.nim` + Win32 Host 同族更新。 |
| `galleryControlHeight` 与原 `controlHeight` 分立；`gallery.button/input` 不改旧签名 | `ui_contract.nim` → 仅薄构造层明确写 34/28 DIP，Win32 `backend.nim` 消费相同 Button 度量；`measure.nim` 仅 Gallery 取画廊字体令牌。旧 normal 仍 36，既有 Notes 和标准目录不改调用。 |
| `CheckState = off/on/mixed`；旧 `checked: bool` 不变 | `core.Event.checkState: Option[CheckState]`；`ui.checkbox` 增重载，`host_protocol.nim` 保留属性供 `styles.nim` 验证并转 `ControlProps.checkState`。Win32 stock `BS_AUTO3STATE` 的实际 Toggle 状态供 UIA 与 GDI 同源消费；`native_edit.nim` 现有结算补 typed 比较、拒绝后以 `BM_SETCHECK` 恢复。相同键禁止在布尔/三态间切换。 |
| 要求语义不静默降级、与历史主题分立 | `backend.nim` 的 `cfCheckState/cfStandardVectorButton` 由 Win32 Gallery 专属声明，其他主题无新必需能力，静态 `galleryAvatar/galleryIcon` 只在对应 Win32 白名单。现有 Field/UIA 注解复用；Gallery 标签点击聚焦同 Field 的原生 EDIT。未改共享列表、Notes 源码、窗口 Runtime 或协议线格式。 |

### P0-C 核验原生现场
- [ ] 核已有授权 Windows x64 交互桌面、Nim/MinGW、截图和键鼠/UIA能力，记录真实 DPI。沿用现有合法环境，不按旧文档启动 Docker VM，不改认证或系统缩放。
- [ ] 复用最近 Notes 96 DPI 独立验收的环境与构建流程，但重新核新产物；历史截图不是新画廊验收。
- [ ] 当前最新现场已知仅96 DPI；实际Windows占用须先协调，禁止按历史连接记录抢占桌面。已知冷资源CI失败单列，不以本轮开工绕过或自动重启调查。
- [ ] 若只有96 DPI，则先定义96 DPI受限交付；150%/200%、IME、高对比和混合DPI未能执行时明确阻塞项，不能宣称完整覆盖。
- [ ] 建立证据索引，包含源码／产物哈希、命令、截图、交互、未验证项。未通过该门不得以 Linux headless 宣布原生展示完成。

## 6. P1：第一批可直接评审的原生样板

### P1-A 独立主题和原生画廊壳

**文件：**
- 新建 `src/leaf/ui/gallery_tokens.nim`、`examples/component_gallery/{main,catalog,model,view}.nim`。
- 按 P0 决策修改 `src/leaf/native_theme.nim`、`src/leaf/ui/{appearance,theme}.nim`、`src/leaf/backends/win32/{capabilities,measure,skin}.nim`；若确需协议扩展，先加契约测试再写 `ui_contract.nim`、`host_protocol.nim` 与 `styles.nim`。
- 新建 `tests/nim/test_ui_gallery_theme.nim`；回归 `test_native_theme.nim`、`test_ui_tokens.nim`、`test_ui_theme.nim`。

**步骤：**
- [ ] 先写失败断言：gallery浅/深调色来自设计，旧主题调色与normal36尺寸不变；窗口模式切换不越过主题族；新必需能力在不支持后端明确拒绝。
- [ ] 执行定点测试确认失败原因是缺失新能力，而非环境或依赖错误。
- [ ] 实现 P0 确定接口及映射，不用扩宽 isShadcn 的语义把其他主题冒充shadcn。
- [ ] 建立四分类导航与每项稳定id；只为首批组件提供已实现示例，其余显示“计划中”而非可用空壳。
- [ ] 真窗浅深切换、窗口缩放和重复打开关闭验证；旧标准目录、Notes workbench浅深均保持原效果。
- [ ] 台账及说明同步更新，自测后交独立验收。

### P1-B 基础交互：Button/Input/Checkbox/Switch/Label/Form

**文件：**
- 复用 `src/leaf/ui.nim` 与 P0 确定的适配层；仅必要时改原生测量／绘制／可访问性。
- `examples/component_gallery/model.nim` 管理受控状态，`view.nim` 组合示例。
- 回归 `tests/nim/{test_ui_components,test_ui_checks,test_ui_fields}.nim`。
- 新建 `tests/nim/test_native_gallery_model.nim`、`tests/windows/test_win32_gallery.nim`。

**步骤：**
- [ ] 先写失败断言：禁用/加载按钮不回调；输入空值和中文长值可编辑；受控回调拒绝不会偷偷改变模型；表单错误不清草稿；导航回来草稿保留。
- [ ] Checkbox 实现并测试未选/选中/半选的明确模型及转换，旧bool调用保持；Switch仍是二态，不混用半选。先固定typed状态再实现Win32/UIA，禁止用字符画框。
- [ ] Button文字和图标组合真实居中；Input保持选区、Undo和IME，不能通过每次重建HWND“刷新”外观。
- [ ] Form先交付组合容器、字段标签、校验及提交/取消回调；不加入网络或持久化后端。
- [ ] 真窗验证鼠标、Tab/Shift+Tab、Space/Enter、禁用跳过、UIA名称/角色/状态与焦点环。
- [ ] 独立复验浅深和长中文场景；记录实际DPI和未验证项。

### P1-C Avatar/Icon 对齐与第一批交付

**文件：** 按现有组合方式新增 `src/leaf/ui/{avatar,icons}.nim`，接入原生画廊；`tests/nim/test_ui_gallery_display.nim` 与 `tests/windows/test_win32_gallery.nim`。

- [ ] 先写失败断言：空姓名fallback、中文/英文姓名和单字头像的可见内容规则；统一图标viewbox/尺寸，布局边界不溢出。
- [ ] Avatar在P1先交付姓名和默认图标fallback；P2 Image就绪后补本地图像头像。台账记录这个范围，不能提前宣称图片头像完成；不隐式联网。
- [ ] Icon使用可移植的受控矢量图形/既有绘图路径；不使用字体中的X/方框/勾字符代替状态控件。
- [ ] 核实际绘制与测量共用指标，浅深背景及各尺寸下居中。
- [ ] 提供能实际打开的 Windows 原生画廊、10项已验收范围、截图与剩余60项状态；不把第一批称为70项完成。

## 7. 后续阶段的功能合同与切片

每个切片统一执行：**失败测试 → 最小实现 → 共享逻辑自测 → 原生真实入口 → 独立验收 → 台账/展示/文档更新**。新文件沿 `src/leaf/ui/<功能>.nim`、必要 typed protocol 与 Win32 host 的既有组织放置；只有确需新原生行为才增加协议，不为普通布局组合增加新NodeKind。

### P2：基础展示与状态
- P2a Textarea/Radio/Toggle：编辑、分组单选、切换按钮可控；键盘、禁用、长文、撤销。
- P2b Badge/Tag/Kbd/Alert/GroupBox/DescriptionList：Badge角标与Tag语义分开；键值布局不截断长中文；Alert沿用可访问实时区域而非静态彩条。
- P2c Progress/Skeleton/Spinner：确定/不确定进度说明、动画生命周期、离页与关闭后不残留计时器；不把模拟任务当业务完成。
- P2d Image/Attachment：本地图片加载/失败fallback、比例和裁切；附件28px轻量删除、恢复焦点；网络上传/下载不在组件默认行为内。
- 优先复用测试：`test_ui_display/alert/skeleton/spinner.nim`及已有原生控件回归。

#### P2 执行决策与回归门

- Textarea、Radio、Badge、Kbd、Alert、Progress、Skeleton、Spinner 直接复用 `leaf/ui`。Gallery 显式打开这些角色，Win32 EDIT／受控 Radio／LiveProvider／受管动画路径不重写；画廊绘制读取同族调色。`gallery.indeterminateProgress(label,key)` 使用共享 Spinner 的动画生命周期，实际绘制独立滑动轨道并通过状态角色对外，无伪造的百分比；确定态是原生 ProgressBar。隐藏整窗停采样；组件隐藏、离页或销毁时卸载拥有的动画。
- `gallery.toggle(label, pressed, onChange, key, disabled)` 使用受控 stock BUTTON AutoCheckbox，`Event.checked` 为请求，图库绘制按下式按钮，UIA 仍提供 Toggle。 `gallery.tag(label,key)` 与 Badge 使用不同角色；`gallery.groupBox(label,children,key)` 为带原生标题的 stock GroupBox；`gallery.descriptionList(entries,key)` 是会换行的垂直键值组合，无新 NodeKind。
- Image / 本地图像 Avatar：调用方仍供 bytes 或已打开的本地 File；不解释路径、URL，不隐式联网。受 8 MiB 编码输入预算约束的 PNG/JPEG/BMP 通过分片属性进入 typed StandardUiProps 的自有源字节，不放 COM 句柄；旧 `ui_bitmap` 有界 BMP 解码仍向后兼容。Win32 Gallery 独占声明 WIC 图片能力，在控件属性应用或 DPI 重建时从内存单帧解码，不在 paint 解码。源长边 ≤10,000、总像素 ≤32,000,000；先核容器/尺寸，再裁切及缩放；目标输出 ≤1024×1024、≤4 MiB，内部统一 top-down 预乘 BGRA。GDI AlphaBlend 合成。WIC/COM 同线程成对释放，临时 DIB/DC 确切释放；使用固定 DIP 盒复用现有控件身份。媒体裁切/合成失败且 DC 可正常恢复时，走 Avatar 原缩写/默认人像或 Image 文字回退，完整 HWND 可访问名称不变。绘制 DC 获取、保存或恢复失败走 Win32 Host 现有错误通道；不在可能残留裁切的 DC 上补画、不转交默认 caption 绘制，也不主动安排重试。Windows 尚未现场验证。
- Attachment 的 `onRemove/onRestore` 必须同传或同省。可恢复模式接受模型更新后保持同一个启用的 28 DIP 移除／可读恢复动作目标，稳定 key/父级下沿原生顺序继续 Tab；只读模式既无移除也无占位按钮。不可恢复移除不在该 API 合同（需要调用者明确指定的其他焦点目标，本轮不引新系统）。焦点与 UIA 仍需现场。
- 回归门：旧主题与 36 DIP、P1 合同不变；共享受控拒绝／互斥、Gallery 能力门、媒体损坏及上限／适配、受管动画挂载／卸载。新增 `test_*.nim` 按既有 runner 自动发现；Win32 fixture 的绘制、EDIT、UIA 与资源断言仅语义检查不算执行。

### P3：结构化输入
- P3a `leaf/ui/structured_input.numberInput` 保留原生 EDIT 草稿，调用方接收可空的已解析值请求并决定接受；用明确 0–6 位十进制整数格点，不累计浮点误差。Enter 提交，Up/Down 增减，Ctrl+Home/End 跳边界，普通 Home/End 保持插入点行为。`slider` 使用整数区间与真实 Win32 Trackbar；拖动、键盘和 UIA RangeValue 写入均提交受控请求。`readOnly` 保留 Tab/显示而阻断写入，仍可接受模型更新；UIA 复用已接受快照、退役与通知机制发布当前值、格点及 IsReadOnly，非 Gallery 能力拒绝。`rating` 为 0 未选／1–5 整星，原生 Radio 焦点/方向/Space 不变；稳定的“n 星” caption 与 DPI 矢量空心/实心星分离。Rating 只读为展示模式，无 Tab 停靠。
- P3b `leaf/ui.select` 单选触发器继续复用原 SelectHost；Gallery 增加真实可编辑 `structured_input.combobox`，受控查询、选中稳定键、空结果、清空及弹层开关。过滤仍使用同一 SelectHost 候选、滚动和提交链，编辑时由原生 EDIT 持有焦点；方向键打开或移动候选；弹层打开时 Home/End、Enter、Esc 操作候选，仅在非 IME 组合时接管。不提供多选参数，浏览器基线两者均为单选。
- P3c `leaf/ui/temporal_input` 使用公历 0001–9999 和严格 `YYYY-MM-DD`。Calendar 受控日期、焦点日/可见月、含端点范围和禁用列表，星期一开周。月按钮和 PageUp/Down 同用目标月限定：只尝试相邻月份，取离目标日最近的可选日期，平手按导航方向；整月不可选即禁用/不发请求，绝不跨过空月。DatePicker 保留可编辑草稿和实际 Popover 日历，Esc 关闭且不选择，手输与选择统一请求、支持清空。TimeField 固定 ASCII 24 小时 `HH:mm`，可选 `HH:mm:ss`；步进以分钟或秒，日边界夹住而非回绕；`readOnly` 用 stock EDIT 只读，保留选取/复制，不发草稿、提交或步进。
- P3d `leaf/ui/format_input.otpInput` 为一个原生 EDIT 与分段进度预览，1–12 位（默认六），ASCII 数字、保留前导零；整段粘贴/退格/选区由 EDIT 负责，拒绝非法或超长结果、不截断，完整通知仅在业务接受且新值完整时触发。ColorPicker 由 HEX 编辑器、RGBA 原生通道滑条和透明棋盘预览组成，sRGB `#RRGGBB[AA]`，动作分别请求接受或取消；不触发采屏、联网或存储。
- 每个输入新增独立状态纯函数测试及Win32真实键盘测试，不仅验证字符串显示。

### P4：弹层与命令
- P4a Dialog 明确只支持模态（复用 `leaf/ui.dialog` 与现有 overlay 层栈）；非模态选用原 `popover`，不扩大旧主题门。两者分别验证真实焦点圈、关闭拒绝、锚点/owner 移动与销毁。Gallery `tooltip` 使用系统 tooltip 窗口、鼠标悬停或键盘焦点与 HelpText 关联；不抢焦点、不由点击触发，不支持禁用触发器。
- P4b `gallery_actions.menu/dropdownButton` 用 stock Win32 HMENU 而不是 ListBox；独立主操作和菜单操作，平面命令，无子菜单/勾选。系统菜单负责方向、Home/End、Enter/Space、Esc，返回后复用进菜单前的 HWND、可见/启用、owner、层栈和 binding/cookie 检查，再核动作快照和稳定 ID；失效等同取消。`command` 为真实 EDIT + 分组原生按钮，EDIT 在候选视口外，最多 64 项的分组候选进入既有垂直 ScrollArea（72–224 DIP，默认 160，受窗口裁切），方向/Home/End/Tab 焦点用现有 reveal；确认查询改变时回顶部，候选删除且焦点遗失时回 EDIT。只发本地命令 ID。
- P4c `gallery_actions.notifications` 为本窗 live 通知堆叠，ID＋generation 区分替换；控件拥有的 Win32 窗口计时器单次超时（取到匹配代次时先 KillTimer，销毁 HWND 自动清理），手动或到期先领取同一个代次门，立即退役计时器；同批未结算关闭最多一次。匹配序号结算后，业务若保留通知，可再次手动请求，不重启定时。焦点归还到调用者明确提供的稳定触发者；本轮不使用系统推送。`sheet` 复用 modal stack、scrim 和滚动，固定宽度的右缘抽屉随 owner/client 交集定位，窄窗夹宽，不声明拖拽/可 resize（浏览器基线无）。
- 优先复用 `test_ui_dialog/select/popover.nim`；新增能力须验证资源全部释放和弹层嵌套失败恢复。

### P5：导航与布局
- P5a `leaf/ui/gallery_navigation`：Accordion 为单开可全关，Collapsible 独立受控布尔，稳定 ID 与同一请求回收焦点；Space/Enter 切换，Left/Right 收起/打开；复用 stock BUTTON、受控复位和既有 UIA 快照桥的 ExpandCollapse。隐藏子树卸载，调用者保留业务草稿。Tabs 用原生 TabControl（一个 Tab 停靠，方向/Home/End 移动候选，Space/Enter 选择），自动关联命名活动面板并拒绝重复/无效选中。Stepper 的完成/current/后续状态取自稳定步骤，prev/next/直接选择共享准入；前进需全部较早必需步骤完成，allowJump 只放开相邻前进限制，禁用不等于完成，回走只能到启用项。校验错误由调用者状态给出。
- P5b Sidebar 使用受控具名分组导航；Toolbar 为以 stock Toggle/按钮水平排列并在窄宽换行，统一测量安排、72 DIP 正常最小宽与 34 DIP 高，窄到不足一项时该项独占整行。行高度超过有界视口用已存在的垂直 ScrollArea，方向/Home/End/Tab 依原焦点显露，长标题省略只影响绘制；StatusBar 左/中/右各独立剪裁与可访问状态。Settings 组合受管 Sidebar 与调用者字段内容，应用/取消/恢复分别是业务回调，内存稿由调用者保存。
- P5c `scrollable` 复用既有垂直 ScrollArea，不接受横向或 ScrollArea 套 ScrollArea。可聚焦具名 viewport。`resizable` 为横排两栏与真实分隔柄，鼠标捕获、DIP 最小宽度、比例千分值及键盘，复用 RangeValue 受控请求（千分比是偏好，实际布局可受 DIP 最小值限制）；拖动到释放时才发请求，Esc 或丢捕获取消。窄于 min 总和时按最小值权重分比例，不负尺寸、无重叠。
- 普通390宽的网页效果仅作参考；原生还需验证窗口最小尺寸和系统实际DPI。

### P6：数据组件
- P6a `leaf/ui/gallery_data`：List 为有界 stock ListView 单选或仅激活（不同于大数据的 VirtualList）；Pagination 用 0-based 页号、40 DIP 控件和 12 DIP 间隔，公开有效页处理，业务掌握接受。DataTable 为 stock ListView 报表列头、行/单元格和复选状态；表头和键盘排序按钮统一发一个 `TableSortChange(order, page=0)`，模型一次接受或拒绝；同列翻转、新列升序，普通分页回调独立。全量稳定排序→分页，跨页选中按稳定 ID、当前页独立三态总开关。整数按十进制数，文本按 UTF-8 字典序，空值总在末尾。
- P6b Tree 采用 stock SysTreeView32：稳定 ID 和 typed 父键图，启用项和已接受展开状态决定键盘/选择；有界预算。懒加载由业务接收 ID/代次和空闲/加载/失败/有子项状态；右键展开意图、失败再展开或显式重试不访问网络，迟到结果需要同 ID、代次且仍在加载。
- P6c VirtualList 复用 `core.virtualList`、固定行高及既有 list_host/row_pool。Gallery 使用 10,000 稳定 ID，首尾按钮将请求交给同一 native viewport，行模型和 late event 仍用既有绑定。headless 量化真实构建数，Windows HWND/延迟待实测。
- 性能报告单列数据规模、分辨率/DPI、物化数量、内存和操作延迟。以实测为准，不把CPU微基准或浏览器动画当原生帧率。

### P7：消息与流程
- P7a `leaf/ui/gallery_messages`：`Bubble` 仅呈现正文与方向，`MessageEntry` 则明确 ID/作者/时间/方向/状态/正文；Marker 用既有矢量专用图标和可读文字。原生 STATIC 读本文字与实际排版使用同一宽约束，气泡填色只在 Gallery 范围。
- P7b `messageScroller`：有界窗口历史（256 条及 256 KiB），复用既有 Win32 ScrollArea，直接测量全部当前 keyed 行（变高，不作估算）。候选选择看更新前已发布的尾距或同 ID 实测行内偏移；删除锚点择近邻，混合插入以最后一个存续 ID 之后识别追加，只保护视口内阅读焦点；外部 EDIT 不阻止近尾追尾，也不改变其焦点、选区或 Undo。显式回尾与焦点揭示走同一 viewport。历史从同批点击中领取单一回执，业务发布接受/拒绝的代次后才能下一次请求；真实键鼠和 DPI 仍需真窗。
- P7c `leaf/ui/gallery_questionnaire`：最多32题，单行文本（纯文或无符号十进制整数）、单选、多选，稳定问题/选项 ID 和带类型的答案。请求携带草稿/页/错误或完整提交快照；前进校验全部前置，回看后保留后续草稿，不清隐含依赖。每个 owner 使用明确提交令牌和闸门，调用者决定再次开放；禁用阻断全部操作，只读保留原生 EDIT 选区/复制及不经校验的前后查看，禁用展示选择控件，最后一页不提交；无请求处理器只显示当前题。真实 IME 待验。
- 聊天UI不等于内置聊天网络服务，本阶段不自动加网络与账号系统。

### P8：复杂专项（仍在70项目标内，不假装已有）
- **P8a TextView／Editor／Diff**：`leaf/ui/gallery_documents`；受控文本/UTF-16 坐标，系统 Msftedit RichEdit，Notes 原 STATIC 不动。正文 LF、单输入≤128 KiB/4096行，最多8192个格式段、JSON结构深度64，Diff 通用只读逐行、工作预算1,500,000个LCS格。TextView 默认纯文本，启用才解释受限 Markdown；仅当已接受全文/格式与成功应用的显示快照和 HWND 读回一致时发安全链接 callback；同 HWND 的旧显示绑定不跨变更投递。RTF 开头整文按字面，不加载 HTML/OLE/RTF。Editor 明确 plain/JSON，原生 Undo/Redo、可见行号、字面前后查找、稳定句柄和不改底本文本的隐藏折叠；Win32 真实选区、折叠、IME 与销毁测试源码，目标检查/C生成不算真窗。
- **P8b Chart／Carousel**：`leaf/ui/gallery_visuals`。Chart 接受具稳定类别/系列 ID 的数据（最多128类、6系列、512槽；缺值、标量、OHLC分型；非零幅度1e-300..1e300）。先归一化再计算范围和比例，有界刻度、五类真实图元、原生可读摘要/可开明细从同一输入产生；Win32 消费原 Canvas 帧，系统高对比用同数据替换配色。Carousel 接受≤32个 keyed Node、active key、playing/loop和500..60000ms间隔。仅挂载接受项，移除当前键按声明顺序回退首项；播放在焦点/悬停/失活/模态等暂停且不补发，以原 Win32 一次周期计时器、Host 绑定与结算仲裁键鼠/自动。验证五类图元/缺值/极值、公开拒绝、真实键鼠/定时与释放源码，以及目标语义/C生成。
- **P8c Dock／GridLayout**：有界稳定面板键、同 owner 停靠/分割和网格槽位，最小尺寸、真实拖放、纯布局数据内存往返；布局改几何不跨父重挂，验证原 EDIT HWND/Undo/选区与序列化。暂不跨顶层浮窗、不隐式持久化。
  - 公开 `leaf/ui/gallery_workspace`：`dock` / `gridLayout` 接收稳定 `WorkspacePanel(id,label,content,locked,minWidth,minHeight)`、完整 `WorkspaceLayout` 与 `WorkspaceRequest`；提案包含 `WorkspaceAction`、基布局和完整下一布局，调用者原子接受或拒绝。控件依 panel ID 固定在同一父下，标题按钮/命令/缩放柄与 body 分离。
  - 最大 8 面板、8×8 轨道、15 个无环 Dock 节点、布局深度 8；每工作区静态内容最多 512 节点、相对深度 20（虚拟化内容走既有上限）。Dock 比例千分值 100–900，8 DIP 可捕获分隔柄；栅格 0–24 DIP gap，按跨距内最小轨道宽/高再共享余量。空间不足成比例压缩、由既有 clip 隐藏，不换槽覆盖。网格碰撞拒绝，不交换、不推挤。锁定面板可阅读/切换但不可移动/缩放；涉及锁定组的分隔提案禁用。
  - 模型/几何版本变化取消捕获；实窗 client DIP hit、拖动中只更新可见落点回执，释放时通过原 Host 队列提交一次。键盘用具名命令或分隔方向键，面板子输入不参与。布局 JSON 是有界、确定性的版本 1 内存往返，只含布局字段；没有磁盘或用户内容。
- **P8d Speech**：Windows 本地 SAPI 能力与语言、设备/权限结果、显式许可后 start/stop/cancel、回调和清理；不隐式开启设备、不云识别。声明可用性及真实错误，离线验协议/目标，新设备现场必须单独授权；模拟不是实现。
  - API `leaf/ui/gallery_speech.speech`：显式 Windows Desktop token 对应 `en-US / zh-CN`、部署已核 CLSID 和 caller 启用；用户单独允许再按开始。账户、在线识别、音频/文字保存、默认设备激活和自动回退均无。装载/探测只核配置及录音设备存在，不创建 AudioIn；缺引擎或语种直接返回不可用。
  - Win32 用进程内 SAPI + 明确本机 AudioIn，成功的 START_SR_STREAM 才是监听。通知直达所属控制；独立隐藏计时 HWND 限 30 秒，最大 16 事实/批、128/会话、单条 2,048 UTF-16 单元且 ≤8 KiB UTF-8。Stop 只保留调用入口已经排队的有界最终结果；Cancel/隐藏/失活/权限撤回/卸载丢未投递结果并清理，不复活设备。语种、离线性与设备权限实际核验另列现场阻塞。
- 三方依赖、远端服务、文件持久化格式属于新的重要取舍，带最小方案一次确认；不是本计划默认许可。

## 8. Review Focus：必须落到测试的五类风险

1. **中文/长文/IME/字体fallback**：P1/P2/P3/P8覆盖长中文、组合输入、选区和Undo；无裁切，不让主题变化重建编辑器。
2. **禁用、半选、受控拒绝与键盘**：P1/P3/P6覆盖回调未接受、非法数据和跨页选择；外观和UIA状态相符。
3. **弹层/滚动/拖拽/销毁交错**：P4/P5/P6覆盖窗口关闭、owner丢失、失焦、历史加载；无悬挂窗口、计时器或重复滚动权威。
4. **DPI/窗口尺寸/主题回归**：P1起每批实测浅深、默认与窄窗，150%/200%有现场则补；旧system/shadcn/workbench不改变；没有环境就显式限制。
5. **大数据和不可信输入**：P3/P6/P8测试越界数值、异常日期、长/坏资源、10k列表、HTML/命令/文件路径输入，预算有界、不执行外部内容。

## 9. 验收、测试和完成定义

### 每个组件通过条件
- 公共API及状态合同清楚；不是仅有构造器或占位标签。
- 本地真实交互、键盘、禁用/焦点/错误等适用状态正确。
- Windows实际入口浅深截图与设计对照，重点检查对齐、层级、留白和可读性。允许有说明的系统字体/装饰差异，不接受行为缺失。
- UIA及资源清理按组件能力覆盖；失败和未测项不能计通过。
- 自测 → 独立验收 → 主控核diff与证据；台账更新为 passed-scoped并写明DPI/平台/限制。
- 同步文档展示与变更记录；设计需求未变时不为了迁就实现偷偷修改设计稿。新真实截图另存，三张v4不可覆盖。

### 已核实的测试命令
共享逻辑（完整入口；平时先跑受影响测试）：
```sh
nim c -r --out:target/nim/test_runner scripts/test.nim
python3 docs/ui/component-gallery/check.py
```

单个共享测试命令模板（P1新增文件存在后使用）：
```sh
nim c -r --path:src --out:target/nim/test_ui_gallery_theme tests/nim/test_ui_gallery_theme.nim
```

真实 Windows：
```sh
nim c -r --out:target/nim/test_win32.exe scripts/test_win32.nim
```

Windows runner带现有v6/PMv2编译链；在非Windows返回NotRun/2，不是通过。新示例需沿用正式CLI/manifest构建路径，不能普通nim c出一个缺DPI资源的窗口冒充入口。

既有CI：`.github/workflows/ci.yml` 调用上述共享和Windows测试。正常开发按影响范围，提交交付须最终SHA全量测试和必要真实UI补验；CI已覆盖的自动化不本地重复。没有提交口令不擅自commit/push。计划阶段未运行这些测试，不能把本节命令当结果。

## 10. 组织与交付节奏

- 主控负责范围、设计和取舍；按届时最新profile选择一个实现负责人，UI角色负责视觉及交互，自测和普通修复由同一负责人持续完成。
- 主控在阶段开始时固定文件归属，尤其 `ui_contract/host_protocol/native_theme/styles` 与Win32共享文件；禁止多个写端并发修改同一组。
- 独立验收复用同内容有效证据，修复后按影响范围复验，不每次重跑全部70项。
- 每批交付包含：可运行的原生目录、组件范围、API说明、实际入口截图、测试证据、已知限制和台账增量。不是只汇报“写了几个文件”。
- 用户已授权全部 P2–P8（60 项），按原路线逐切片冻结并独立审查后继续，不重复问是否开发下一批。Windows 现场无合规入口时保留独立阻塞结论，不把原生合同降格为模拟。架构变化、外部依赖、设备权限或不兼容 API 才集中补问。
- 不承诺自动后台更新；后续相关代码任务将文档/画廊/台账作为同一切片必做项。
- 本计划本身不批准提交、部署原生应用、切换执行模型、启动额外环境或更改系统设置。
