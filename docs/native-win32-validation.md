# Windows 原生表单开发与验收

**2026-10-31 当前入口：** Windows 默认使用 Win32，省略 backend 即可；`leaf pack --target windows` 生成无渲染桥接 DLL 的 ZIP，SDK 使用原生 schema 2。当前测试与发布状态见[进度](progress.md)，使用方法见[原生表单](../examples/native_forms/README.md)和[打包](packaging.md)。下文带日期的验收数字均保留其历史输入范围。

当前代码／CI 状态统一见[开发进度总览](progress.md#当前总览2026-11-16)：`8b683ca` 的官方 Windows runner 已实际编译／运行成功，不再是仅 18 套代码生成检查的阶段。runner 动态收集 `tests/windows/test_*.nim`，不代表全部 `probe_*.nim` 或现场矩阵通过。身份、日志和未关闭门见[Windows 验收](windows-acceptance.md)。下文日期化数字仅保留对应历史输入，不批准完整平台或资源／现场门。

2026-10-18 后续[真实窗口补验](windows-window-validation.md)：GPUI ABI1/2 本批任务流程、native_forms 键盘与基础 UIA 通过，期间发现原生模型标签缺字、resize才恢复的视觉失败；现已补局部客户区失效与屏幕回归，八套97/0开发自测及独立复验通过，重建应用的原键盘路径自然态完整。原失败保留。真实 IME、物理混合双屏和完整辅助技术 H 门仍未关闭；下方历史 NotRun 表述保留其日期范围。

**Win32 内部 FFI 的编译门：** 修改句柄或回调声明时，用真实 STRICT SDK 编译并链接 `tests/windows/test_win32_strict_abi.nim`。它把 HWND 表和 raw pointer 表放在同一程序中，并用 SDK 原型检查枚举回调、HDC 和监视器调用；仅比较 `sizeof` 或生成 C 不足以发现表槽指针类型错误。随后构建正式计数器、控件套件与 Gallery；核实产物导入及内嵌 manifest，不以交叉链接替代 Windows 官方工具链和实窗运行。

## 当前范围

A2 提供 Windows x64 原生表单后端：column、row、text、button、input、checkbox、toggle、progress、tag、separator、spinner。toggle 使用系统 checkbox 语义。默认后端已为原生；项目可省略 backend，显式 `"backend": "native"` 仍有效，其他后端被拒绝。

原生后端支持有限 DIP 线性布局、系统字体测量、稳定控件身份、输入事件排队、受控值结算和递增 `resetToken`。普通同值响应保留编辑选区；组合输入期间延后冲突模型；显式 reset 在接受模型后的安全 turn 取消组合并设置最终值。平台句柄不进入 DSL、JSON 或业务事件。

Win32 的 row／column 布局使用现有样式 `min_width`、`min_height`、`max_width`、`max_height` 约束节点外框（含 padding，单位 DIP），不限制用户能把顶层窗口缩到多小。最小值大于最大值时取最小值；父容器空间不足时仍遵守最小值，由原有裁剪处理溢出。增长到上限的节点把剩余空间留给仍可增长的兄弟；拉伸也不能突破上限。测量先约束宽度再算换行高度，最后才按窗口 DPI 换算像素。只修改或移除约束无需重建控件。真实窗口回归在 `tests/windows/test_win32_controls.nim`，须在 Windows 运行；本条不扩展其他后端的能力声明。

Win32 的线性布局仅在子项显式指定正数 `flex_shrink` 时收缩。主轴空间不足时，按“收缩因子 × 基准尺寸”分摊不足；遇到最小值（未指定时为 0）便停止收缩，由其余可收缩项继续分摊。固定 gap 不参与收缩，全都达到下限后仍然裁剪溢出。存在正余量时，`justify: around` 让首尾各留半个额外间隔，`justify: evenly` 让首尾和子项之间各留相等的额外间隔；两者都保留原 gap。专用 split 分配和虚拟列表固定行槽仍由各自的布局规则决定。

普通 Win32 页面可在无装饰、无标题的 `row`／`column` 上指定 `overflow: visible`。它不改变布局尺寸或原生父子关系，只让子控件越过这个容器的内容边界；最近的 hidden 祖先和顶层客户区仍会裁剪。原生窗口区域取自身及可见子片段的并集，空隙不会挡住下层按钮；重排仍按同父控件原有的原生 Z 顺序。稳定 key 的切换不会重建 EDIT；若切换把正在编辑的控件完全裁掉，用空区域保留焦点与选区，而非让被裁掉的像素响应鼠标。

此能力限普通页面分支。带装饰或非默认 variant 的 visible 容器、标准 UI 角色、导航、Canvas、虚拟行、ScrollArea、overlay／popup 等专用域与 visible 分支相交时明确拒绝；互不相交的兄弟分支不受影响。默认仍是 hidden。实窗验收入口为 `tests/windows/test_win32_controls.nim` 的 `plain Win32 visible overflow` 套件（实际窗口区域、命中、焦点和失败恢复），目标 C 代码生成不能替代该验收。

普通页面上无标题、默认 variant 的 `row`／`column` 也可指定 `overflow: scroll`。容器先按有限视口和现有 padding、gap、min/max、grow/shrink 等规则布局；哪个轴还有溢出，就显示哪个轴的系统滚动条。计算包含当前 DPI 的滚动条占位，一条出现可能带出另一条。嵌套滚动容器的内部内容不扩大外层范围；同 key 更新保留并按新范围夹紧偏移，退出 scroll 后清零。原生滚动条支持逐行、翻页和拖动；滚轮优先纵向，仅横向溢出时可用普通滚轮，Shift+滚轮或水平滚轮可横移。多行 EDIT 仍处理自身滚轮。普通容器原有的不透明背景和 compatible 装饰过滤规则仍适用；非容器、标准 UI 角色、列表／行、导航、Canvas、overlay／popup 等专用域不借此获得通用滚动能力，独立兄弟分支不受限。标准 ScrollArea 保持原有纵向协议。实窗夹具见同一文件的 `ordinary Win32 container scrolling` 套件；交叉链接不代表实窗操作已通过。

Win32 普通 `text`、原生 `input`（单行或多行 EDIT）和 `button` 可分别设置 `font_size`（1–256 DIP，可带小数）和 `weight`（normal／medium／semibold／bold，对应 GDI 400／500／600／700）。未指定的字段沿用该主题角色的原值，字体家族不变；具体字形仍由 Windows 的字体映射器选择。字号按当前 DPI 四舍五入为像素字符高度，不用 LOGFONT 的零高度冒充指定值。超出样式范围时 strict 拒绝，compatible 报告并仅移除不支持的字段；若环境换算后不在 1–16384 像素内，原生操作明确失败。多行 EDIT 在工作台主题下继承阅读字体，移除样式后恢复原角色字体。其 auto 高度按一行字体度量，而非文档行数；固定与填充高度仍由布局决定。容器、标准 UI 角色（含 RichEdit）、专用阅读文本及其他种类不在此范围；不新增颜色、字体家族或其他平台的能力声明。

实窗验证：带 v6／PerMonitorV2 manifest 运行 Windows runner。控件套件检查实际 HFONT、GDI 换行、按钮理想尺寸、编辑状态、失败恢复及资源释放；它还挂载未修改的 `examples/counter.nim`，检查 28 DIP 粗体标题、64 DIP 数字和点击更新。独立实际入口可用 `examples/project` 的既有项目配置构建并运行，核对 “Leaf Project” 26 DIP 标题与默认大小的计数、Add 交互，在不同 DPI 的显示器间移动后再核对。对照真实客户区显示和窗口所选字体；同一 DPI 上发送失效消息并不等于跨显示器验收。

普通 Win32 `text`（STATIC）与原生 `input`（单行或多行 EDIT）可分别设置不透明 `color` 和 `background`。支持 `#RGB`、`#RRGGBB` 和 alpha 为 `FF` 的 `#RRGGBBAA`。未给的字段仍由当前系统／控件主题决定；高对比模式和原生禁用态优先，选区、插入光标和输入法仍由 EDIT 绘制。占位提示保留原主题提示色。可编辑 EDIT 使用父窗口的 `WM_CTLCOLOREDIT`，原生只读 EDIT 使用 `WM_CTLCOLORSTATIC`；这不新增只读属性。修改／移除颜色只重绘该 HWND。系统画刷或按绘图 DC 设色的 stock brush 都是借用的，不创建按颜色缓存的画刷。

按钮、容器、标准 UI 角色（含结构化只读输入与 RichEdit）、专用阅读文本和其他种类不在此切片内。每个字段独立校验：半透明色、边框、全局 opacity 等未声明装饰在 strict 下拒绝，在 compatible 下报告并过滤，不丢弃有效的另一个字段。其他后端能力不变。

独立实窗入口：原 `examples/counter.nim` 的 Count 应为 `#93C5FD`、说明文字应为 `#9CA3AF`，点击“增加 +1”后颜色保持；在 Windows x64 的 v6／PerMonitorV2 runner 中，`test_win32_controls` 检查实际计数器颜色与数字笔画像素，`test_win32_theme` 对照同父未着色控件、EDIT 客户区像素、换肤、选区、只读／禁用、失败回滚和资源。还需在获准桌面检查实际视觉、IME 和高对比切换；目标 C 生成与 headless 快照不是这些结果。

颜色、字体等装饰受 capability 策略约束；required 能力不足在挂载前拒绝，compatible 可报告装饰降级。最早 A2 批次不含列表、导航或打包；后续已加入 Win32 列表、导航及本轮 Windows ZIP。Canvas 绘图、交互、tween／transition 已实现，示例见 `examples/simple_canvas.nim`、`examples/canvas_interaction.nim`、`examples/canvas_animation.nim` 与 `examples/canvas_transition.nim`；限定于 Windows VM／96 DPI／software 的验收不外推到硬件或高 DPI。Android 保留独立原生入口。各自历史测试不代表完整 T2、资源预算、视觉或全平台验收通过。

## 构建和运行

需要 Windows x64、Nim 2.2.6+、MinGW GCC 与 windres。在项目根目录用 PowerShell 执行；将工具目录加入 PATH，或把 NIM 设置为 nim.exe 的完整路径。

```powershell
nim c --out:target/leaf.exe src/leaf_cli.nim
./target/leaf.exe doctor --backend native --target windows
Set-Location examples/native_forms
../../target/leaf.exe build --backend native --target windows
../../target/leaf.exe run --backend native --target windows
```

`examples/native_forms/leaf.json` 已选择 native，因此可省略后端参数。原生构建不调用 Cargo、不构建或复制 leaf_gpui.dll，主 EXE 嵌入 Common Controls v6 和 PerMonitorV2 manifest。

纯检查可在支持的主机运行，不加载窗口后端：

```sh
cd examples/native_forms
leaf --check
leaf --headless
```

这里的 `leaf` 指加入 PATH 后的 CLI；命令从当前目录向上查找 leaf.json，无需项目路径参数。native 窗口构建要求 Windows x64；未配置跨平台编译会明确报错。native 不支持 `--watch`。已构建的原生程序也可使用 `--check` 或 `--headless`。

## 自动化验证

Windows 根目录执行：

```powershell
nim c -r --threads:on --path:src scripts/test_win32.nim
if ($LASTEXITCODE -ne 0) { throw "Windows native tests failed" }
```

runner 自行生成并链接每个测试 EXE 的 manifest；无需预先生成 `.o`。它动态扫描 tests/windows/test_*.nim，2026-10-18 c207e48基线共有七个套件，包含新增的组件宿主与任务集成；覆盖宿主 ABI/线程/关闭、真实 stock HWND、prepare/discard/restore 与失败资源重试、系统字体测量/缓存、事件来源隔离、受控输入及组合消息、完整 native/headless 构建和应用启动/关闭、PE manifest、复杂输出路径及 GPUI 隔离。非 Windows 执行该 runner 输出 NotRun、退出码 2，不能作为 Windows 通过证据。

本批新增 `test_native_redraw.nim`，当前修复输入为八套97项，开发与独立验收均97/0/0；它需解锁、控件未遮挡的交互桌面，真实屏幕自然态像素不能由 caption/模型或强制重绘后的对照代替。具体输入与完整日志见[真实窗口补验](windows-window-validation.md)。上述七套/历史数字仍按各自基线保留。

平台无关回归：

```sh
NIM=/path/to/nim /path/to/nim c -r scripts/test.nim
```

自动化 `WM_IME_*` 消息覆盖适配器时序；它不证明真实 IME 或辅助技术体验。失败注入仍调用实际系统 API，只在指定调用点失败，不用假 HWND 替代实际资源。

### 普通事件与 Canvas 回归

普通处理按本轮任务访问 Canvas、已捕获指针、待重置编辑器、待发布 UIA 状态和 Carousel。单选组维护只访问组及选项。多个待处理控件沿原有控件表顺序执行。`test_win32_input` 在 128 个静态控件旁检查空闲和单次 reset 的访问次数。

Canvas 内容变化在事务提交前绘制。内容变化本身无需重排，窗口尺寸、DPI 和滚动仍走几何路径。提交期间到达的重入重绘在普通处理阶段重新失效。同一 Canvas 的已接受场景和候选场景可共享数据与填充规则相同的不可变路径资源，资源仍计入既有预算。`test_canvas` 检查绘制与重排次数、资源数量、拒绝后的命中场景和设备重建。固定帧 CPU 对照使用现有 [Canvas 性能诊断](../benchmarks/CANVAS_PERFORMANCE.md#固定工作量诊断非正式性能基线)。

隐藏或最小化窗口暂停托管动画，显示后按可见时钟恢复。窗口没有待处理的布局、弹层发布或恢复工作时，若增量仅改变 Spinner、indeterminateProgress 的角度或 Skeleton 的透明度，Win32 只更新对应控件的绘制属性并请求重绘，保留已接受的布局和 UIA 语义。混合更新和结构变化仍走完整预检。`test_win32_spinner` 检查预检次数、滚动与裁剪、编辑状态和失败回滚，`test_win32_skeleton` 检查脉冲绘制。

## 真人验收清单（H 门）

2026-10-11 主分支集成回归：合并数据库迁移功能后，Linux 全量 70 个套件通过，707 项成功、0 失败，5 项 Windows 专用检查跳过。合并后的 CLI 通过 Windows x64、threads:on 的 Nim 静态检查；本次集成未重跑真实 Windows 自动化，沿用开发版已有证据。CLI 保留当前目录项目解析，并接入 `build/run/doctor/pack` 的后端选择；原生项目 `--check` 和拒绝 `--watch` 有集成回归。Linux GPUI 测试使用本机已有的 `/tmp/mui-display/usr/lib` 依赖目录。

在解锁的普通用户桌面运行同一个 native_forms 示例，记录 Windows/Nim/GCC 版本、用户令牌、输入法版本、实际 DPI、步骤和结果。开发 VM 的 elevated 测试不能代替普通用户验收。

0. 使用“切换输入模式”分别选择 echoValue、rejectValue、trimValue；“组合期间更新冲突模型”开启冲突路径。“尝试失败候选并重置”应被校验拒绝，旧界面保留；随后“恢复候选”以原 token 接受并执行重置。该示例故意保留业务状态修改，以核对 UI 发布和业务回滚的边界。
1. 使用 Tab / Shift+Tab 在输入、checkbox 和按钮间移动；Space 切换 checkbox，Enter 提交输入。观察计数只增加一次，窗口关闭干净。
2. 使用 Microsoft Pinyin 和 Microsoft Japanese IME 分别输入、候选选择、确认及取消；组合期间点击重置，确认取消后模型和 EDIT 值一致。同一 resetToken 不重复取消，下一 token 可再次重置。
3. 输入中文、日文和 emoji，改变光标与选区，执行同值响应；选区和控件身份稳定。业务拒绝/格式化后显示最终模型；快速连续输入不被较早事件覆盖。
4. 在两个实际不同 DPI 的屏幕之间移动窗口，调整大小、切换系统主题和字体；记录客户端 DIP、像素边界、裁剪和字体变化。不得用向同屏发送 WM_DPICHANGED 代替此项。
5. 使用 Narrator / Accessibility Insights 检查名称、角色、值、禁用状态、焦点顺序和键盘操作；核对 checkbox/toggle 的系统语义。

任何一项尚未执行都记 NotRun，并保留具体限制；全部 H 项完成并通过独立验收后才可批准 A2 平台支持。

## 本轮自动化证据（2026-10-11）

实际 Docker Windows 11 开发桌面（Session 1，elevated）运行永久 runner，五套 77 项全部通过，退出码 0；运行编号 `3f7fd70997054bf0a8c43300427d2b7d`。其中包括真实 HWND、系统字体和主题、失败清理重试、输入结算与 reset、实际 ABI、移动 Unicode/空格/`$` SDK 路径构建、PE manifest、加载模块及表单启动关闭。当前环境为 Nim 2.2.6、MinGW GCC 16.2.0；链接器报告多 manifest 合并诊断但返回 0，应用实际 resource XML 和 Common Controls v6 检查通过，保留原始日志。

Linux 全量 57 套、511 项通过，5 项已有 Windows 环境测试跳过；另执行 headless 二进制 ldd/nm、链接指令和生成 C 检查，未引入 GPUI/Vulkan/Win32 图形依赖。

完整五套之后，新增恢复身份回归在同一真实 Windows 环境复跑 input 套件，15 项全部通过（运行编号 `d017074ebad94982be7609075e3302c2`）；合计覆盖 78 项。该测试将旧 ID/cookie 与当前真实 HWND 组合，并保留实际旧绑定事件，验证 restore 后隔离；未执行强制操作系统数字句柄复用的压力测试。

这批结果仅作为开发版交付证据。上方 H 清单仍全部 NotRun，后续单独验收；不能据此批准普通用户桌面、真实 IME、跨屏 DPI 或辅助技术支持，也不表示 A3/Android 已完成。


## 普通用户 Windows 实测后的修复（2026-10-11）

用户在 Windows 11 普通桌面、150% DPI、Nim 2.2.6、官方 MinGW GCC 11.1.0 的实测中，通用/发布套件最近结果为 63/70 通过、7 套失败，Win32 为 4/5 通过、1 套失败。该结果包含 LF 副本复测，不能称为一次全量成功。此前 elevated 开发桌面证据仍是历史记录，不能代替这次普通用户结果。

本轮修复涉及 Windows discovery 的失败 BuildJob、模型编译诊断完整捕获、watch 的可移植编译屏障、迁移符号链接 fixture 的能力检测、DPI 尺寸断言，以及仓库内 Windows 10 头文件与 LF 约束。DPI 测试从实际外框像素增大并保持窗口位置，验证实际客户端像素与 DIP 一致；同屏消息仍不作为跨屏证据。无创建链接权限时，只跳过链接专属测试，普通路径与元数据验证继续执行。

修复后的 Windows 自动化、100%/150%/200% DPI、MinGW 11、普通用户链接权限矩阵仍需在真实 Windows 运行并记录。Linux 回归和 Windows 目标 Nim 静态检查均不能替代这些验收；真实 IME、双屏不同 DPI、Narrator/Accessibility Insights 的 H 门保持待验。

本轮 Linux 同一候选代码的完整 `scripts/test.nim` 回归：70 套，710 项通过、0 失败、5 项平台相关跳过，进程退出 0。日志与摘要保存于主目录 `target/nim/windows-report-fixes/`；包含 CRLF 红绿对照、两种 checkout 回归、无 Git 的 17 套 model 回归及 11 项 Windows 目标静态检查。上述结果不替代真实 Windows 运行或独立验收。
