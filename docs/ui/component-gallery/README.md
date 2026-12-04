# Leaf 组件画廊

这是 Leaf 的 **70 项浏览器视觉与交互基线**，不是 Leaf 原生控件实现或截图。组件分为基础 31 项、表单 12 项、布局 13 项和高级 14 项；按演示方式分为互动 44 项、静态 14 项和模拟 12 项。模拟示例不代表原生或后端能力，具体边界标在各组件卡片上。

- [页面入口源码](index.html) · [组件清单](manifest.json)。

## Windows、Linux、Android 原生能力表

从仓库根目录运行以下命令，看 70 个组件逐项的 **Windows / Linux / Android** 状态及各列合计。不加参数只打印合计并执行相同的离线检查；命令成功表示台账结构与浏览器基线一致，不表示三端功能完成。

```sh
python3 docs/ui/component-gallery/check.py --native-table
python3 -B docs/ui/component-gallery/test_native_coverage.py
```

[原生能力台账](native-coverage.json)按[组件清单](manifest.json)的 ID 一一对应，每行保留 P1–P8 阶段和独立的三端结论：

- **Linux 同一交付 Gallery 包（统一 506 文件合并源码）：69/69 个非语音 ID 的关键回归通过。** 在 GTK 4.14.5/X11（Xvfb）从默认 Button 走正式入口：59 项实际操作键鼠并断言结果，9 项本轮实窗目视；Image 引用同一最终包此前 `independent.md` 的既有目视，不重跑、不计旧包。最终包 tar `c2fcf8e8…`、包内 ELF `43ee9f5e…`，见新报告 `merged-linux-delivery-r1/gallery-package-regression.md`。[同包证据索引](linux-package-evidence.json) 锁定该 tar、ELF、报告及证据清单的完整 SHA256。旧 R3 R1 索引与 `6160fdb4…` 工件证据保留为具名历史副本 [`linux-package-evidence-r3-r1.json`](linux-package-evidence-r3-r1.json)，可追溯但不再作为当前入口。此次不签 Speech、Notes、Wayland、真实 IME、读屏、硬件加速或其他平台现场门，也不等于 Linux 平台完成。
  默认矩阵不读取私有原件，不运行 GUI。若持有原件，在仓库根目录运行 `python3 docs/ui/component-gallery/check.py --linux-package-root "$R"`（`R` 指向索引所列的 `merged-linux-delivery-r1` 目录），可复核统一包 tar、包内 ELF、报告、69 行 ID/判据与证据散列；Image 行的既有截图哈希由索引的 `inherited_image` 固定。
- **Windows**：`platforms.windows = "legacy"` 引用同行原字段；`nativeStatus` 是唯一状态，`api/example/tests/evidence/limitations` 保留原始 API、示例、测试、依据和适用范围。[Win32 Gallery](../../../examples/component_gallery/README.md) 的 67 项是历史 Windows 11 x64、96 DPI 等**逐项限定**的通过，不是本次重新实测。Skeleton、Spinner、Speech 仍阻塞，不算通过。历史 VirtualList 的通过也不代表 #44 冷态资源预算通过。
- **Linux P1 R1：10/10 项限定通过。** 仅限 Linux x86_64、GTK 4.14.5/X11、默认 900×640 的正式画廊入口，冻结 ELF SHA256 `4d243b30831ef3a3e921e7d52cfa36ddc0bb554a2ad7392d94dc0287d81edfcb`。独验 `gallery-p1-linux-r1-independent.md` 定点回归原九项，并确认两项缺陷关闭：从表单或布局返回“基础”后能操作 Accordion 并进入 Checkbox（P1-X11-01）；浅深主题下 Checkbox 禁用行完整，三态接受/拒绝与 Tab 跳过禁用项正常（P1-X11-02）。不外推至其余 60 项；未验 Wayland、真实 IME 候选窗、高 DPI、其他尺寸或读屏。
- **首版 Linux P1 仍记整体不通过**：`gallery-p1-linux-independent.md` 对应 ELF SHA256 `4164b2bae8b941a520d930fad54b06f6f886fb79667632fbe06ef31d222cf96a`；当时九项限定通过，Checkbox 因禁用行被裁整项失败，共用的返回“基础”导航也失败。台账中首轮证据与 R1 的逐项观察分开记录。
- **Linux 书架历史范围不变**：Input 的单行筛选、Label 普通文字显示和 VirtualList 等高行筛选/窄窗滚动仍只证明原书架场景。Gallery 的点击标签聚焦与撤销有单独的 P1 证据；VirtualList 没有因此获得 Gallery 验收。
- **Linux P2 首版：正式入口 9/14 限定通过，5/14 阻塞。** 独验 `gallery-p2-linux-independent.md` 在 GTK 4.14.5/X11、默认 900×640 的正式 ELF（SHA256 `6cda97cf141b9e95378a9af6a391d736c7b752e14b9f80d552e0be8bb4bb6a65`）验证 Alert、Attachment、Badge、Image、Kbd、Tag、Textarea、DescriptionList 和 GroupBox。Radio、Toggle、Progress、Skeleton、Spinner 仅在指定初始页的诊断 ELF（SHA256 `1b96d857092728140a58a6ed75238699d1ac1f13725547d4b0a1fba7e8ddc3d8`）实测，不能替代用户操作。
  该版 **P2-X11-NAV** 有四个断点：Marker → Message 被拒；“基础”的“首个 P3”→ Rating 被拒；开关往前 → Stepper 被拒；Tag 往后 → TextView 被拒。无观察器时也留在旧页。旧 ELF 的结论保留。
- **Linux P3 首版整体未通过：正式入口可达 9/10，7 项限定通过、2 项实测失败、1 项阻塞。** 独验 `gallery-p3-linux-independent.md` 对应 GTK 4.14.5/X11、900×640 正式 ELF（SHA256 `66b3fbb48b3d84075beb5693d05cd8b0d6f5db5751c00622b60f6c13af47328f`）。Select、DatePicker、TimeField、OtpInput、ColorPicker、Rating、Slider 限定通过。Combobox 能过滤和回填已接受值，但下拉按钮无可见标识，拒选后焦点离开查询框（P3-X11-01）；NumberInput 直接聚焦后的数值操作通过，但点击“副本数量”不能聚焦编辑器（P3-X11-02）。高级分类被首项 Diff 阻断；独立 Calendar 不沿用 DatePicker 内嵌日历的结果。
- **截至 P3 R1，Linux P3 跨版本累计 9/10 项限定通过；独立 Calendar 仍阻塞。** 原七项沿用首版。独验 `gallery-p3-linux-r1-independent.md` 仅在 GTK 4.14.5/X11、默认 900×640 的正式 R1 ELF（SHA256 `50f93e36a5eb9e0aaf64f14f87722775939bad659314ff3c551c3d95e9c59304`）定点复验两项：Combobox 箭头可见，拒选后可继续键入；NumberInput 点击标签可聚焦并用 Up 步进，离页重进后仍有效。两处旧缺陷在 R1 定点通过，不是 R1 一次全测九项。
- **截至 P3 工件，P2 跨版本累计 12/14 项限定通过，2 项仍阻塞。** 原九项的观察仍绑定首版 P2 ELF。只有原先阻塞的五项在 P3 ELF 上定点复验：经 Rating 抵达 Radio、Skeleton、Spinner 并验证动作或停帧；Progress 被 Message、Questionnaire、Stepper 阻断，Toggle 仍被 TextView 阻断。不是同一 ELF 的十二项复测，也不是 P2 整体验收通过。
- **Linux P4 首版整体未通过：正式入口可达 4/8，3 项限定通过、1 项失败、4 项阻塞。** 独验 `gallery-p4-linux-independent.md` 对应 GTK 4.14.5/X11、默认 900×640。正式 ELF（SHA256 `ea2b9f57bf83780569fc9164b114196a4408083b6ce1c7a595d670d00814ee81`）上，DropdownButton 的动作计数、单层 Dialog 的模态与还焦、Popover 的锚定与受控关闭通过。Notification 的计时、拒绝、手动关闭及离页清理通过，但浅深主题均裁掉标题下部（P4-X11-01），整项失败。
  冻结诊断 ELF（SHA256 `44817476a93f3f2d6bd280ae7b6d1d9c84f1df7d8645b5f8c88b84dd71bd7005`）只改变初始页。Menu、Command 的正式入口被 Diff 阻断，Sheet 被 Resizable 阻断；三页均仅诊断交互通过。Tooltip 的正式入口被 TextView 阻断；诊断页有键盘焦点时 Esc 可隐藏，仅悬停时 Esc 不隐藏（P4-X11-02）。后者不计为正式页实测失败。AlertDialog 为单独安全夹具，不增加正式页数；本轮未用 P5 的 Sheet。
- **Linux P5 正式入口 8/10 项限定通过，2 项阻塞。** `gallery-p5-linux-independent.md` 对应 GTK 4.14.5/X11、默认 900×640，正式 ELF SHA256 `101039f85e0438d612b93dc3fc7560f2aca19b278858491651d1dad9dd5bd7c6`。Accordion、Collapsible、Stepper、Resizable、Scrollable、Sidebar、StatusBar、Toolbar 通过。Tabs、Settings 被高级首项 Diff 阻断，仅在诊断 ELF（SHA256 `7efa28d8fca56100acb5b3cb12e265d25ec219d94546e859f537d2825408649a`）指定初始页后验证了行为。正式 Toolbar 有四项；245 / 1080 DIP 的 12 项压力结果来自独立夹具，不作正式页证据。
- **截至 P5 工件，P4 跨版本累计 5/8 项限定通过、3 项阻塞。** P5 工件只定点复验三项：Sheet 经 Resizable、Scrollable 正式可达，单层抽屉交互通过；Notification 浅深主题的标题不再被裁（P4-X11-01），计时、手动关闭与离页清理也通过。Tooltip 仅在新诊断 ELF 关闭了仅悬停时 Esc 不隐藏的问题（P4-X11-02），正式路径仍被 TextView 阻断。Menu、Command 沿用 P4 的阻塞结论；未在 P5 重测 P4 全部八页。
- **Linux P6 冻结正式 Gallery 可达 0/5；诊断直达的受测交互通过 5/5。** `gallery-p6-linux-independent.md` 对应 GTK 4.14.5/X11、默认 900×640。正式 ELF（SHA256 `0be717d1892ec57edf233dcb474d0e474b2126722056879fd7ab9e5f36337c35`）进高级分类时被首项 Diff 阻断，无法到 List、DataTable、Tree、VirtualList；Pagination 从左右两侧分别被 Message、Questionnaire 阻断。诊断 ELF（SHA256 `07ebc9877e6a0271dd499ac786bb605167e5de5dbd98aacd4326a6c47a1d0d88`）以指定 ID 启动，分别验了列表选择与激活、分页与拒绝、数值排序与跨页勾选、树的本地加载失败与重试，以及万行虚拟列表。这些交互不算正式路由通过。
  在 P6 首轮，VirtualList 的“限定通过”只来自原书架筛选与窄窗滚动。P6 诊断的 10,000 条数据仅挂载 9–11 行，离页降至 0；点击末行正确选中 `record-10000`，但一次选中后视口提前数行，不签保持末尾滚动位置。
- **Linux P7 正式入口 5/5 项限定通过：三项显示、两项交互。** `gallery-p7-linux-independent.md` 对应 GTK 4.14.5/X11、默认 900×640，正式 ELF SHA256 `5cc41591f12ab004ec0f2460838186519242928092410734ccd7ebbb8e88d1b6`。Bubble、Marker、Message 只验显示，不含写操作；MessageScroller 验证随尾、离底未读去重、前插锚定及离页解绑；Questionnaire 验证受控输入、校验、拒绝、提交去重及重置。
- **P7 首版工件另复验两项，不计入上述五项。** Progress 正式可达，确定态／不定态交互和离页停帧通过；P2 因此跨版本累计 13/14 项限定通过，仅 Toggle 仍阻塞。Pagination 从 MessageScroller 可达，尾页、键盘跳页、拒绝和数据缩减正确，但页码与总条数汇总标签仅 13 px 宽，实窗不可读（P7-X11-01），整项失败。这是新正式 ELF 的观察，不改 P6 冻结工件的正式可达 0/5 与诊断交互通过 5/5。
- **Pagination 在 P7 R1 正式入口限定通过（P7-X11-01）。** `gallery-p7-linux-r1-independent.md` 对应正式 ELF SHA256 `bc4304e10db069309d119e4a7f819b121ad7be542e81330d833c4975079f4f8e`。GTK 4.14.5/X11、900×640 浅深两主题均可读全尾页、跳页、缩减后的汇总；拒绝跳页保留已接受页、实际记录与按钮状态。360×460 可通过纵向与水平滚动读取汇总并操作控件，不是单屏响应式重排。相邻 MessageScroller、Progress 只核可达，未重新验收。
- **Linux P8 跨批复验：指定的 11 项均从同一正式入口可达，核心交互 11/11 限定通过。** `gallery-p8-linux-unlocked-independent.md` 对应正式 ELF SHA256 `24d770b77e6aca959c9a77ccaf0e8c7d4350277c410fcc6b657bb201fb7b4c19`，GTK 4.14.5/X11、900×640。从默认 Button 经基础的开关、Tag、TextView 到 Toggle、Tooltip；高级首项 Diff 可进入，按目录抵达独立 Calendar、Command、List、Menu、Settings、DataTable、Tabs、Tree、VirtualList。以上是该 ELF 上的交互观察，不是 P8 新增七项、Speech 或 SDK 新应用包的复验。
  VirtualList 仍只计一格：原书架筛选/窄窗滚动、P6 诊断万行和本次正式 Gallery 各有自己的证据。相同 P8 输入的修前对照（ELF `593ae7d5b3c50d144ffc70da91eab981057caf3d18dff4533b795fe7fa339533`）已选 record-10000，却失焦到 9992，offset 从 339780 提前到 339694，末行移出视口。修后选中与焦点均为 10000，offset 保持 339780，末行 y=186 仍可见；显式跳首归零，拒选第 2 条保留模型 10000、焦点在第 2 条。两版离页后均释放原滚动窗，不是退出时才释放。
- **Linux P8 八项：7 项正式限定通过，Speech 未实现、仍阻塞。** `gallery-p8-linux-independent.md` 对应 GTK 4.14.5/X11、900×640 的正式 ELF（SHA256 `24d770b77e6aca959c9a77ccaf0e8c7d4350277c410fcc6b657bb201fb7b4c19`）。从默认入口验证 Diff、TextView、Editor、Carousel、Chart、Dock、GridLayout。Chart 的 160 px 视口需滚动看完整图；Dock 的坏候选回滚只在额外 X11 夹具验证，不是正式页操作。表单 OTP 请求进入 Speech 时被明确拒绝，保留 OTP 的树和画面；这是能力边界，不是语音通过。
  **历史批次跨版本累计 69/70 个 ID 限定通过，Speech 阻塞。** 各格保留原工件和适用范围；下述同包独验是独立证据，不回填历史批次。
- **Android 正式目录：24/70 项可打开，全部待设备验收。** `android-catalog-p2/independent.md` 静态核对正式 APK（SHA256 `52406e05bafaff60a4a65693c3ced8ed3defa8c993aeccc7f3eb41a2332307f9`）；不是中间包。可达性来自同切片的 ABI11/12 冻结 Nim owner 与真实 View 的 JVM 分段复验，不是安装 APK 上机。基础 17/31、表单 3/12、布局 4/13、高级 0/14；46 个“未接通”按钮禁用，向 owner 直接送点击也被拒，未据此更改这 46 个组件的台账状态。
- **Android 菜单候选 R4（未合入工作树）：** 基于冻结 P2，新增 Menu 和 DropdownButton，ABI15/16 共 26 项可从目录打开。APK SHA256 `1d805e9fca23f17b28455b272756cfdc5bb587ce818b202538775c1d9ac490a2` 的静态检查及 Nim owner 生命周期独验通过；`android-actions-p2-candidate/r4/independent.md` 记录真实帧复验。JVM 为开发者分段测试，未验真机或端到端 JNI。R5 在此基础上新增 Notification，目录开放 27 项；APK SHA256 `3e8d9181e641f219e36bd93d55775e99fd38790a2a5d4fdde545dc98c7718314` 的静态检查、Nim owner 和通知专项 JVM 独验通过（`android-actions-p2-candidate/r5/independent.md`）。本轮只定点实测新增页，不是 27 项逐页回归。R8 另接通 Tooltip，目录开放 28 项；APK SHA256 `1c43086d45651098c213ac92594c7cf8f4e5fcdc50cebfa059fea0d5b0bb4654`，`android-actions-p2-candidate/r8/independent.md` 以 Activity 宿主定点复验关闭 R7 的旧手势误关新提示、IME 解绑后迟到回调误退页面两项失败。未验系统回调投递。上述候选不替换 P2 基线，不改变逐项台账或设备通过数。
- **Android Dialog 候选（未合入工作树）：** 同一冻结 P2 谱系开放 29 项。本轮只独验新增居中对话框；APK SHA256 `e40fbde6bac439fce4c1c81b61263d5ec99ef99a3de4b1f185148b7a103c7289` 静态通过，真实 Nim owner 与 JVM 定点通过。另在主界面已变更且模态已关闭后注入提交异常，分段回放恢复原页面、对话框和焦点。见 `android-dialog-p2-candidate/independent.md`；非端到端 JNI、真机或全部目录项验收。后继 Sheet 候选开放 30 项。APK SHA256 `b0a99a0430636fd6e44f80b0c69559c04bf8e24ad3f89368ed940059f550b042` 静态独验及 Sheet 定点通过（`android-sheet-p2-candidate/independent.md`）：贴右沿、合成 IME 下可滚动到取消/应用，拒绝关闭和回放保留中文草稿、焦点与选区。非真机或同包全测。Popover 候选开放 31 项；APK SHA256 `001a10808130dafbc663882b357e185d53bb3ca0e7a965bd3d0edfa799650ed4` 静态及独立分段验收通过（`android-popover-p2-candidate/independent.md`）。实测外点不阻断背景操作、拒绝关闭保留弹层，提交故障回放恢复网格、弹层和焦点；未签系统 Back/IME 或真实设备。 **Command 候选：** APK SHA256 `70ce8cc7da12739de7f350b1008264e3b132bb86e3454030a51e8cc825df4900` 的静态和定点独验通过（`android-command-p2-candidate/independent.md`）；原生滚动、已接受查询提交及拒绝条件通过，未开放其他 P3 结构化输入。至此在 P2 私有谱系中，P4 八项分别有冻结候选的定点独验证据；同一 Command 候选的组合独验确认 ABI15/16 各 32/32 项能从默认手机目录进入并返回原分页，ABI11/12 各维持 24/24 项（`android-command-p2-candidate/combined-independent.md`）。ABI16 抽验跨批切页、暂停恢复和横向尺寸变化后的草稿、焦点及旧计时清理；逐项可达与交互证据分列，不代表 32 项均实测完整交互、设备旋转或真机通过。
- **Android P5 展开／折叠候选（未合入工作树）：** APK SHA256 `b9735d6ac74bbc681d7dbec1c99839825db1cd7db182cbe17130471712ff5f60` 开放 34 项。Accordion、Collapsible 的静态和定点独验通过（`android-disclosure-p5-candidate/independent.md`）：拒绝不改变状态，接受折叠会卸载正文并拒绝旧事件，重开恢复状态且不抢外部焦点。仅新增两页有本轮定点证据，原生无障碍动作不等同于真机 TalkBack。 后继 P5 导航候选开放 38 项；APK SHA256 `778a34bd32b8699242f1d7b9f90a4cffa2fc269a96737393aa75642fe60d2c8c` 静态门及 Stepper、Tabs、Sidebar、Settings 定点独验通过（`android-navigation-p5-candidate/independent.md`）。通用 Card、Toolbar 在该候选仍被拒绝；未逐项重测其余页面或真机。 后继布局候选开放 42 项；APK SHA256 `0a3a963355f1b244f16360ea326ba54b52caa7d2ce750c8a529db7c55432a042` 的 Resizable、Scrollable、StatusBar、Toolbar 静态及定点独验通过（`android-layout-p5-candidate/independent.md`）。正式工具栏四项与 16 项压力夹具分开；缺冻结文档清单，未运行 `test_android_gallery`。P5 十页均有各自候选的定点证据，不代表 42 项同包逐页功能或设备验收。
- **Android P6 数据候选（未合入工作树）：** APK SHA256 `504c2a8d162fa8c210a41d9e7ee6a04ff5a6ab6e880331f83a1b23b1063cef1f` 开放 47 项。List、Pagination、DataTable、Tree 定点通过；VirtualList 第 10000 条可触达，接受／拒绝选择及滚动位置正确，但应用新帧后键盘焦点跳到「返回分类」，未通过焦点保持（`android-tree-virtual-p6-candidate/independent.md`）。本轮不签 P6 整体或真机，不改变书架原有证据。
- **Android P7 消息候选（未合入工作树）：** APK SHA256 `560a8908a7ffbef357ce3ab41f37875e720d86cf9083d45508f183d7b3c3a7df` 开放 52 项；新增五页定点独验通过（`android-messages-p7-candidate/independent.md`），显示与交互证据分列。此工件另关闭 P6 末项失焦：第 10000 条在更新、拒绝和接受后保留原控件、焦点与偏移，主动移焦不被抢回。保留 P6 首版失败；未重跑 P6 其他四页或设备。
- **Android P8 文档候选（未合入工作树）：** APK SHA256 `d03361bda0629ed91b56fa78c26f405048ded36bdc4776a31e769ebe51008483` 开放 55 项；Diff、TextView、Editor 静态和定点独验通过（`android-documents-p8-candidate/independent.md`）。216 DIP 文本重排与选择复制、受控链接不启动外部应用、保真折叠及同一缓冲区原生撤销均实测；不外推折叠／重置后的撤销历史、整包逐项或设备。 后继 P8b 候选开放 57 项；APK SHA256 `8b666ed68b02baa4674d179ca96d0a217ee7aa757731b917753753a16f37aca9` 的 Carousel 和 Chart 静态/定点独验通过（`android-visual-p8b-candidate/independent.md`）：最后一个暂停条件解除后轮播才重新计时；离页、暂停或失去窗口焦点后旧计时不触发；真实 Android Canvas 执行五种图表绘制并核对明细、两主题颜色和窄窗。不是五图全环境矩阵、目视或真机验收。 后继 P8c 工作区候选开放 59 项；APK SHA256 `feac754f7ac269f998b1a36ef5f04fd92a3901a4abb8a5dbf6df2091cc7f7cf3` 的 Dock 和 Grid Layout 静态/定点独验通过（`android-workspace-p8c-candidate/independent.md`）。坏帧在准备阶段被拒，主界面和编辑器未变，并非提交后回滚。Speech 未接通，59 项不代表同包全项或真机通过。
- **Android P3 首批输入候选（未合入工作树）：** APK SHA256 `0b7843fafd9d8ee9ebe6471b61590ff129899818189dc49c7bb1449d8e544e7f` 开放 62 项；NumberInput、TimeField、OtpInput 静态和定点独验通过（`android-named-inputs-candidate/independent.md`）：标签聚焦与受控步进、时间校验与旧输入连接失效、本地六位仅一次通知及前导零保留。未接真实认证，不签其余 P3、设备或真机 IME。 后继范围／颜色候选开放 65 项；APK SHA256 `bc3c62455ac70dc79705120bd02232ea65056428fda5a49eabc4fe282836db22` 的 Slider、Rating、ColorPicker 静态与定点独验通过（`android-range-color-candidate/independent.md`）。实测取消拖动不发请求、评分焦点独立于选中、RGBA 与透明棋盘像素、取消后编辑器不重建。像素与布局来自宿主，不签真机目视或同包全量。 日期候选开放 67 项；APK SHA256 `fb2eb51daa9cf4c919b34131d743137b41429669477d4785e9eaaaa2cf6d6faa` 中 Calendar 与 DatePicker 分别从正式目录进入，静态与定点独验通过（`android-calendar-date-candidate/independent.md`）。验了禁用日期、连续无效值提示、拒绝后留弹层、接受关闭还焦与合成 IME 优先；未验系统手势、真机或整包全量。
- **Android 同一非语音候选：** APK SHA256 `a64cb0b81c50e9244c2574a141fab999f685c566f3ec3df546d3d3e08f9fbfe4` 静态通过；ABI15/16 各由默认手机目录进入 69/69 个非语音页并返回原分类分页，Speech 不可用（`android-select-combobox-candidate/independent.md`）。最后新增 Select、Combobox 定点独验，并抽验 Select → MessageScroller → Dialog → Select 的状态、视口清理和模态返回。逐项可达、实际交互与历次同版本证据分列；未合入工作树、不等于逐项真机交互或端到端 JNI。
- **统一源码候选（506 文件，未合入工作树）：** `three-platform-merged-source-candidate/` 保存共同 Gallery 源码的完整输入清单、合并决策与平台工件。Android 合并 APK `c7c60276567e6babcc0fa4c2c8998838fc5db8a5b8067d388db3b7598b740d9f` 已有静态独验。同一冻结源码的真实 Nim owner 与真实帧 JVM 另证 ABI15/16 各 69/69 个非语音页从默认目录进入并返回原分类、原分页，Speech 保持禁用（`three-platform-merged-source-candidate/android-gallery-final-dynamic/independent.md`）；未运行指定 APK，不计作真机、逐项交互或端到端 JNI。与父包证据分列。同版平台自动化另有 78 项 Nim owner、95 项 JVM 新增通过（`three-platform-merged-source-candidate/android-platform-automation/independent.md`），不是安装或设备验收。同源书架与 Notes APK 另有静态及正常任务分段独验（`merged-android-apps/independent.md`）。Linux 的统一 SDK 与应用交付专项见 `merged-linux-delivery-r1/independent.md`、`merged-linux-delivery-r1/apps-independent.md`。Windows 目前仅有同源语义检查及 C 生成；没有本版 PE 或实窗结论。
- **后续整合候选（仅文档／消息布局两处差异，未合入工作树）：** Android Debug APK `f4243138…` 通过静态及同源消息定点独验，未装机，不能覆盖安装父包。Linux tar `46166327…` / ELF `c026842c…` 在 GTK 4.14.5/X11 从解包原件通过 Editor 和 MessageScroller 定点实窗独验；不移签旧包的 69 项结果。报告：`integrated-gallery-candidate/independent.md`、`integrated-gallery-candidate/linux/independent.md`。
  两个新 ABI 的 24 页均走过页内返回，回到原分类、原分页。只有 ABI12 的 Textarea、Radio、Toggle、Attachment、Alert、GroupBox、Progress、Skeleton、Spinner 另抽查了 owner 的系统 Back begin/confirm；不是实际系统按键或手势。P2 各项的编辑、选择、只读显示和动画等证据按 ID 记录；真机视觉、输入法、读屏、最低 API 和 16 KiB 设备加载仍未验。
- **Android P1 旧版兼容路径（无四分类目录）。** 独验 `android-gallery-ime-independent.md` 核了旧 Gallery APK（SHA256 `a633a062c090fdf1f796668c7d2e990538e068df96bb1cd2a79a130a292f20aa`）的文件身份；此前以 ABI9/10 的上一项/下一项遍历十页，并在 SDK34 JVM 绑定 Views。本次复核旧帧仍从默认 Button 遍历 P1，不表示 ABI9/10 也支持 ABI11/12 的四类目录及 P2；没有在旧 APK 或设备上运行。书架静态检查和更早的控件夹具各保留原范围。
- **Android Notes IME** 是另一份 APK（SHA256 `2f7e29aff4c5114f71f599f86ab1da07ecba66946caa21b8e518ae303a4a0cb8`）：清单及双 ABI resize 导出已核，正常视口/焦点/草稿和返回路径仅有分段证据。旧独验快照中 Activity 在可恢复 resize 失败后停止调度。新目录切片仅在 owner / JVM Activity 与主 Looper 分段复验中关闭此反例：可恢复失败不提交错误高度、不自排重试，普通帧继续并接受下次合并布局；不可恢复失败仍停止。不改旧结论，不代签新 Notes APK、真实输入法或设备 Back。

Linux/Android 中，`no-implementation-evidence` 是共享的“尚无实现证据”记录：此端尚未收录该组件对应的原生实现或实测材料，证据为空、无已验范围；**不等于确认未实现**。其余记录用 `status` 区分：`planned`（待实现，需明确的缺口依据）、`unverified`（有源码、夹具或相关能力，但目标行为待验）、`passed-scoped`（仅限定通过）、`blocked`（阻塞）与 `failed`（范围内实测失败）。零失败不代表通过。

新增或更新记录时，用 `evidence` 列出源码、示例、测试或原件路径；`scope` 描述核过什么，`limitations` 说明不能外推什么。通过或失败还必须在 `observation` 引用含环境、快照和实际行为的原件。仓库路径相对仓库根目录；`agent-artifacts/…` 相对本机状态目录，`target/verification/…` 为历史本地工件。私有证据不随页面部署：静态校验检查引用和范围，不会自动晋级。只有新的独立实测原件能支持晋级，不能用源码、自测或其他平台结果替代。更新 Windows 结论时应保留历史细节，并显式复核原有状态断言。

## 本地预览

从仓库根目录运行，不需安装项目依赖：

```sh
python3 -m http.server 8000 --bind 127.0.0.1 --directory docs/ui/component-gallery
```

在浏览器打开 [http://127.0.0.1:8000/](http://127.0.0.1:8000/)，结束后按 Ctrl+C。需通过 HTTP 加载 ES 模块和组件清单，不能直接用 `file://` 打开页面。

## 冻结的旧版设计图

以下是原预览入口引用的三张 v4 静态图，原样归档。它们不是 70 项画廊的运行截图，不随画廊更新；[校验文件](baseline/checksums.sha256) 用于检查原图字节是否保持不变。

**01 · 浅色基础组件**

[![浅色基础组件 v4](baseline/01-light-components-v4.png)](baseline/01-light-components-v4.png)

**02 · 深色基础组件**

[![深色基础组件 v4](baseline/02-dark-components-v4.png)](baseline/02-dark-components-v4.png)

**03 · 表单与数据展示**

[![表单与数据展示 v4](baseline/03-forms-and-data-v4.png)](baseline/03-forms-and-data-v4.png)

## 持续更新

本目录是画廊的唯一维护源；局域网公共预览目录只是部署副本，未配置自动同步或定时任务。

1. 组件或样式需求变更时，同步更新这里的示例和共享样式；涉及名称、类别、链接或模拟边界时，也更新 `manifest.json`。清单规模或分类有意变更时，同步修订本页统计和自检预期。
2. 从仓库根目录运行静态检查（Python 标准库，不依赖服务或网络）：

   ```sh
   python3 docs/ui/component-gallery/check.py
   ```

   检查组件清单的数量、唯一性、路由和对应示例，核对本地页面资源、README 链接及三张冻结图的哈希。
3. 用上面的本地 HTTP 命令打开画廊。检查受影响组件的单项直链、实际交互及适用的鼠标/键盘状态；查看 1280、390 像素宽的浅深色效果，确认无意外裁切、重叠或资源错误。共享样式变更时抽查相关组件；改导航时补测分类和搜索。
4. 独立验收通过后，从本目录将已验收的 HTML、CSS、JS、SVG 和 `manifest.json` 同步到既有预览服务的 `component-gallery/` 部署目录，再验证 LAN 入口加载的是同版文件。不把私有证据、日志或检查脚本部署到公共目录，也不触碰兄弟 `component-demo/`。在下方记一行变更；需要更新 LAN 文档时，只同步这份 README 和 `baseline/` 的归档副本。

### 简要变更记录

- 2026-11-22：70 项浏览器画廊通过验收；补齐 DataTable 分页、全量排序与跨页选择。
- 2026-11-22：缩小 Attachment 的移除按钮；增大 MessageScroller 和 Pagination 的列表留白。三项局部复验通过，原三张 v4 图不变。
