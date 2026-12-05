# Leaf 应用写法与实现清晰度 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 补齐声明式应用写法的常见能力，让真实交互的代码清楚、一致，并守住状态安全和执行成本。

**Architecture:** 复用 component DSL、managed runtime、原生控件和旧 State API。先补输入及样式组合，再固定语义与组合行为，随后推广样板、整理 Notes 与模板，最后收敛宏内部实现。兼容层保留，性能优化以测量为前提。

**Tech Stack:** Nim 2.2.6+、ORC、Nim unittest、现有 SQLite、Win32/Android 原生路径。

**Spec:** [设计说明](../specs/2026-11-21-code-clarity-design.md)。两份文档一起交给实施者；本文件是待执行方案，复选框不表示已完成。

## Global Constraints

- Nim 2.2.6+，沿用 ORC、现有依赖和测试入口；不增加第三方依赖。
- 保留现有公开 API、位置参数顺序、控件 key 和默认行为；新能力采用追加的可选参数。
- 保留 state/model 的事件批次、拒绝回滚、所有权、快照与只读 prop 规则。
- 数据库写入与 UI 提交不是联合事务；不能承诺 UI 拒绝会撤销已完成的数据库写入。
- Windows x64 是原生验收目标；Linux headless 只证明共享逻辑，Android 构建不等于设备验收。
- 不引入 actions、computed、watch、通用字段绑定或新的任务系统。
- 不批量格式化全仓库；不重写 vendor、数据库模型、原生后端或历史迁移 fixture。
- 本轮交付设计与开发计划；执行时逐任务验证，保留工作区已有修改。

## Review Focus

- 回车提交与禁用按钮存在不同入口：空白姓名不能确认；成功和失败均不丢输入。任务 1、6。
- 带副作用的动态 styles：只求值一次、不修改原表；动态冲突在提交前失败并回滚状态。任务 2。
- 渲染局部捕获与事件草稿读取不同：连续事件批次、循环闭包、异常后恢复不能悄悄改变。任务 3。
- 相同内部 key 的多个组件：完整 ID 操作独立，重排后状态跟随业务身份。任务 4。
- 保存失败、归档与收藏：草稿保留，元数据操作不顺便保存正文；数据库副作用边界明确。任务 7。

## 开始执行前

先阅读 spec，记录 `git status --short`、HEAD、Nim 版本。2026-11-21 制定方案时，README 与多份验证文档已有修改，并有两张未跟踪截图；不能把这些修改当成本计划产物提交或恢复。实施时重新检查实际状态。

在执行阶段按 using-git-worktrees 技能确定隔离方式；写计划不需要移动工作区。每个任务按“测试或特征化 → 最小修改 → 对应检查 → 审阅 → 独立提交”执行；纯重构先让现有测试通过，无需人为制造失败。

默认输出目录为 `target/nim/clarity/`，日志和性能原始产物进入 `target/clarity/`，均不作为源码提交。独立编译进程使用不同 nimcache，不能并行写同一缓存。

在任务 1 的任何产品代码修改之前，先执行任务 5 列出的 before 组件基线命令，并记录 Counter 与 Booking 的冷/热编译耗时、源码身份；任务 5 的探针在后续建立，不把已修改后的运行时数据标成原始基线。如果初始基线本身不通过，先记录并定位，不能把它当作本轮改动的回归或放宽验收。

编译计时采用相同编译器、参数和机器：为每个应用建立独立且首次不存在的 nimcache，第一次是冷编译，同一命令紧接着再执行是热编译；分别保留 Nim 编译摘要与外层经过时间。任务 10 在新的 after 缓存路径重复。不得删除或混用工作区原有缓存来凑“冷编译”。

## 文件责任与依赖

| 文件或范围 | 职责 | 任务 |
| --- | --- | --- |
| `src/leaf/declarative_fields.nim` | textField 绑定与底层参数转发 | 1 |
| `src/leaf/component_dsl.nim` | 样式组合、宏诊断、转换可读性 | 2、3、9 |
| `src/leaf/components.nim` | 内部 helper 的导出边界 | 2、9 |
| `tests/nim/test_declarative_components.nim` | 输入、绑定、重复组件与拒绝回滚 | 1、4 |
| `tests/nim/test_component_dsl.nim` | 样式、词法作用域、读写时机 | 2、3 |
| `tests/nim/test_component_diagnostics.nim`（新） | 真实编译失败的消息与位置 | 3 |
| `tests/nim/test_component_read_cost.nim`（新） | 确定性的 snapshot 与复制计数 | 5 |
| `benchmarks/components.nim` 及 verifier | 现有结构性能基线，不改报告 schema | 5、10 |
| `examples/counter.nim`、`examples/booking/` | 推荐应用样板 | 6 |
| `examples/native_notes/application.nim` | 完整编辑切片的阅读结构 | 7 |
| `src/leaf/templates/scaffold/home_page.nim`、`model_home_page.nim` | 两种 CRUD 模板均保持页面名称 | 8 |
| README、入门与声明式指南、示例说明 | 与实际可运行代码保持一致 | 3、4、6、8 |

顺序：1 → 2 → 3 → 4 → 5 → 6 → 7 → 8 → 9 → 10。任务 1—5 构成第一批，6 是样板交付，7—9 是后续整理，10 是最终集成门。虽然部分测试可独立进行，宏相关任务不得同时修改同一文件。

## 通用验证命令

以下命令从仓库根运行；Windows 将产物名按工具链实际结果使用 `.exe`。先建立输出目录。单套测试使用：

```sh
nim c -r --path:src --nimcache:target/nim/clarity/cache_declarative --out:target/nim/clarity/test_declarative_components tests/nim/test_declarative_components.nim
```

下文列出的每个测试文件都按此形式替换测试名、输出和 cache。成功标准是进程退出 0、所有测试通过；编译失败用例由它们的测试进程检查子进程非零，不能把外层进程失败当成功。

全量共享回归：

```sh
nim c -r --out:target/nim/test_runner scripts/test.nim
```

## Task 1：补齐 textField 的现有输入能力

**Files:** 修改 `src/leaf/declarative_fields.nim`；测试 `tests/nim/test_declarative_components.nim`、`tests/nim/test_notes_controls.nim`。

**Interfaces:** 输入与输出精确签名见 spec 的 textField 声明。原有四个位置参数不动；追加参数顺序为 onSubmit、styles、resetToken、variant、multiline。`leafModels_textField` 的返回数组共 9 个元素，只有第一个为 `"value"`，其余为空字符串。

- [ ] 增加失败测试 `text field forwards native editing options`：同一个 DSL 控件设置 multiline=true、resetToken=42、variant="ghost"、styles 的 width="full"；通过 normalizeProps 检查对应类型化属性，输入中文与换行后 model 和文本一致。
- [ ] 增加 `text field submits the current draft in one batch`：参考现有 batch 测试组织 change 和 submit；提交回调读取最新草稿。覆盖禁用控件拒绝交互、原四位置参数仍能编译。
- [ ] 运行新增用例，确认失败原因是新增参数尚不存在，保留日志。
- [ ] 扩展签名、model signature 数组和转发；只保留框架自有 onChange，不新增第二个写入通道。保持原默认值。
- [ ] 扩展宿主拒绝用例：change 被拒绝后模型、文本、revision 不变；下一次合法输入成功。运行本任务两套测试及 `test_component_drafts.nim`。
- [ ] 审阅参数兼容与原生属性投影，提交 `feat: complete declarative text field options`。

## Task 2：允许布局简写和 styles 无冲突组合

**Files:** 修改 `src/leaf/component_dsl.nim`、必要时 `src/leaf/components.nim`；测试 `tests/nim/test_component_dsl.nim`、`tests/nim/test_component_view.nim`。

**Interfaces:** 继续使用 `Styles = Table[string, string]`。动态合并需要时增加 `mergeLayoutStylesInternal*(base, layout: Styles): Styles`，只供生成代码使用，通过 components 的 except 列表隐藏；不增加公开样式 API。normalizeView 的输入输出仍为 NimNode。

- [ ] 增加成功用例：padding/gap 简写分别与块内 styles 表、命名 styles 表、动态 Styles 变量组合，结果属性相同；width: fill 仍输出 full。
- [ ] 增加拒绝用例：同一简写两次；简写与静态 styles 重复；命名和块内 styles 同时出现。重复值即使相同也拒绝。
- [ ] 增加动态测试：计数函数返回 styles，构造一次计数为 1；原表完全不变。动态表含 padding 时与 padding 简写冲突，抛出包含属性名的 UiError。
- [ ] 运行用例确认现有实现拒绝合法组合，然后实现 AST 归一化。静态冲突在编译时报错；无法静态确定时走动态合并。只在混用路径调用 helper，各表达式只求值一次。
- [ ] 增加事件触发动态冲突用例：已接受的状态和宿主树不变，后续无冲突事件恢复。运行本任务两套及 `test_component_compat.nim`、`test_animation_dsl.nim`、`test_canvas_dsl.nim`。
- [ ] 审阅 Canvas 隔离、命名参数与块属性路径，提交 `feat: compose layout shorthand with explicit styles`。

## Task 3：锁定读取语义并改善宏诊断

**Files:** 修改 `src/leaf/component_dsl.nim`、`docs/declarative-components.md`；扩展 `tests/nim/test_component_dsl.nim`；新建 `tests/nim/test_component_diagnostics.nim`。复用 `tests/nim/migration_compile_support.nim` 的 compileProbe，不新建编译测试框架。

**Interfaces:** 不改变状态 API。诊断测试使用 `compileProbe(files, mainPath, run=false): tuple[code: int, output: string]`；每个用例使用独立完整 Nim 源码。

- [ ] 特征化同一批次内 `count = 0; count += 1; count += 1` 得到 2；渲染期间计算的局部变量保持该次值，而事件直接读取 count 能看到先前草稿写入。检查宿主拒绝与事件异常后下一次操作恢复。
- [ ] 增加循环按钮测试：点击每个按钮记录各自业务 ID，重渲染后仍然正确；与局部同名变量、嵌套 block 和 imported model 测试一起运行。若发现现有缺陷，先最小复现，再单独修复，不能藏在排版提交里。
- [ ] 新诊断套件检查非零退出、文件 `probe.nim` 的位置，以及稳定消息片段；不对整个 Nim traceback 或生成符号做快照。固定消息分别包含 `prop is read-only`、`assign a new managed value`、`managed variables can only be assigned in event handlers`、`duplicate property`、`use a button action block or onClick, not both`。
- [ ] 对前三类追加用户绑定名和修复提示；例如只读 prop 提示改用本地 state 或 model 输入。为原地字段写给出“copy the value, edit the copy, then assign it”的提示；保持 copyLineInfo 指向原始节点。
- [ ] 保留 model 类型不匹配的原生 Nim 检查与 not compiles 测试，文档明确其诊断范围。运行 DSL、declarative、diagnostics 三套。
- [ ] 文档加入挂载、渲染、事件三个求值时机，以及 view 局部捕获与事件读取对照。提交 `fix: clarify declarative state diagnostics and semantics`。

## Task 4：验证重复组件、身份和列表操作

**Files:** 扩展 `tests/nim/test_declarative_components.nim`、必要的 `tests/nim/test_component_lists.nim` 用例；更新 `docs/declarative-components.md`。生产查询 API 保持不变。

**Interfaces:** 使用现有 `Runtime.find(key): MountedNode`、`MountedNode.children`、`MountedNode.id`、`Runtime.dispatch(id, event)`。局部查找 helper 仅放测试内；找零个或多个匹配应失败，不返回第一个蒙混通过。

- [ ] 构造两个内部 key 相同的 Stepper：组件使用 adults/children 作为 key，外层 host 容器分别用 adults-panel/children-panel。先用 Runtime.find 定位 host 容器，遍历 children 找到 plus 的完整 ID，点击后两个值独立变化，确认全局短 key 的派发仍拒绝歧义。不得假定组件 key 本身可以被 find 查到。
- [ ] 使用带本地 state 的列表子组件，给业务 ID 稳定 key；对 A 操作后插入 C、交换 A/B，确认 A 的状态不转移到 B。删除后不得继续向旧 ID 写入。
- [ ] 运行 `test_declarative_components.nim`、`test_components.nim`、`test_component_lists.nim`、`test_component_navigation.nim`。
- [ ] 文档提供通过返回的 MountedNode.id 派发的实际示例，注明虚拟列表必须先 materialize；不手写路径编码，不承诺所有子节点都已物化。
- [ ] 提交 `test: pin reusable component identity behavior`。若出现生产缺陷，修复应另列行为变更提交并补回归。

## Task 5：建立状态复制和组件更新成本基线

**Files:** 新建 `tests/nim/test_component_read_cost.nim`；复用 `benchmarks/components.nim`、`scripts/verify_component_performance.nim`。只在发现应用重复读取问题时修改对应应用函数；本任务不修改 snapshot 机制。

**Interfaces:** 探针通过现有 `stateValue(initial, snapshot=..., equal=...)` 注册自带计数的快照函数；用本地计数器记录 snapshot 次数和复制元素数。不增加运行时公开计数器。

- [ ] 用独立的 1、100、1000 条记录状态运行相同的显示、单项编辑、拒绝提交、再次编辑流程；记录每一步计数。明确复制计数是探针度量，不是 RSS 或真实字节分配。
- [ ] 将探针引入时的源码身份记为 read-cost 基线，后续 Notes 和宏整理使用同一探针对照；它不用于证明任务 1—4 的复制成本变化。全计划的结构开销使用执行前已有的组件基准。
- [ ] 加入确定性断言：直接读取和一次读取后局部复用得到相同可见结果；更多直接读取不会被误称为免费；拒绝后的已接受值不变。写入后的读取不得复用写入前的局部缓存。
- [ ] 运行新套件和 `test_component_state.nim`、`test_component_drafts.nim`、`test_component_commit_memory.nim`。
- [ ] 核对“开始执行前”已在产品代码更改前保存的组件基线，使用 release、ORC 和 nimAllocStats。命令如下；3 份报告必须同一二进制、同一源码状态生成。不得在任务 5 覆盖原始 before 文件。

```sh
nim c -d:release --mm:orc -d:nimAllocStats --out:target/nim/clarity/components benchmarks/components.nim
target/nim/clarity/components --static 100 --iterations 200 --warmup 50 --rounds 3 --output target/clarity/before/components-100.json
target/nim/clarity/components --static 1000 --iterations 200 --warmup 50 --rounds 3 --output target/clarity/before/components-1000.json
target/nim/clarity/components --static 5000 --iterations 200 --warmup 50 --rounds 3 --output target/clarity/before/components-5000.json
nim c -r --out:target/nim/clarity/verify_components scripts/verify_component_performance.nim target/clarity/before/components-100.json target/clarity/before/components-1000.json target/clarity/before/components-5000.json
```

- [ ] 对相同构建元数据保留原始报告、源码状态和命令。只消除已证实的同一次纯计算内重复读取；没有发现问题则记录结论并结束本任务，不创造缓存优化。
- [ ] 提交探针及必要修复，消息 `test: measure managed state read costs`；后续任务 10 生成 after 报告，与 before 分组校验后比较，不把不同 metadata 报告拼进同一次 verifier。

## Task 6：统一 Counter、Booking 与入口文档

**Files:** 修改 `examples/counter.nim`、`examples/booking/application.nim`、README、`docs/getting-started.md`、`docs/declarative-components.md`、`examples/booking/README.md`；扩展 `tests/nim/test_examples.nim`。复用 `tests/nim/test_tooling.nim`、`tests/nim/test_diagnostics.nim`。

**Interfaces:** 保持 `counterApp*(): Application`、`bookingApp*(): Application` 和各自入口不变；Counter key 为 count/add/reset，Booking key 为 name/confirm/confirmation。可在 booking/application.nim 添加私有 `bookingConfirmation(name: string, day: Date, guests: int): string`，仅处理格式化，校验仍在每个入口明确执行。

- [ ] 先运行现有 Counter 交互和拒绝回滚测试。记录标题、窗口尺寸、样式、禁用状态，重构不改变这些输出。
- [ ] 将 Counter 的 init/render 回调替换为 component/state/view 与动作块；保留 counterApp，布局样式可使用任务 2 的组合能力。
- [ ] 为 Booking 增加真实应用测试：空白姓名的回车不产生确认；输入 ` Ada `，回车和点击都生成相同裁剪后内容；重复提交稳定。提交失败不清空姓名。若抽格式化函数，两个入口共用它，避免重复拼接规则。
- [ ] 接入 textField 的 onSubmit，在事件中读取当前 name/day/guests；不能复用 view 中可能过期的 confirmation 候选。共享的普通函数放在组件外并只处理值；managed 赋值保留在 onSubmit/动作块内，不放入未经事件转换的普通 lambda。
- [ ] 运行 `test_examples.nim`、`test_tooling.nim`、`test_diagnostics.nim`、`test_declarative_components.nim`；编译运行 Booking 的 --check/--headless，并验证 name、confirm、confirmation。
- [ ] README 和指南引用实际可编译节选，标明低层 API 仍支持；布局段、数据段、动作段通过自然分组阅读，不新增嵌套语法。
- [ ] 提交 `refactor: align introductory apps with declarative components`。README 已有编辑必须按实际 diff 合并，不覆盖此前内容。

## Task 7：整理 Notes 的完整编辑切片

**Files:** 修改 `examples/native_notes/application.nim`；使用并必要时扩展 `tests/nim/test_native_notes_app.nim`；回归 `test_native_notes.nim`、`test_native_notes_launch.nim`、`test_notes_controls.nim`。

**Interfaces:** 在原文件内提取私有 `renderEditor(model: Notebook, storage: NotesStore, state: State[Notebook]): Node`，涵盖无选择和有选择两条分支。保持 notesApp、Notebook、snapshot、persist 的签名以及 title/body/save/favorite/archive/saveStatus/editor 等 key；不增加新的组件挂载边界。

- [ ] 先运行现有应用测试，固定编辑 A→切 B→回 A 的草稿、保存后重开、空标题、数据库错误、收藏归档不保存正文、导航和标签行为。
- [ ] 提取 editor 构建段到 renderEditor，根 render 读成导航、列表、编辑区三个段落。只搬动编辑段；不同时拆所有文件，不引入 props 包装类型。
- [ ] 保留回调按 note.id 查找当前 draft 的方式、正文 CRLF 处理、snapshot 和 input resetToken；不能将旧 State 传入 textField 的 ModelBindingInternal，也不能调用旧 State.set 写 managed 变量。
- [ ] 检查事件闭包与数据库错误处理没有被移动到渲染期。新增必要断言：切换记录后 title/body 的 reset token 对应当前记录，失败后仍可编辑并再次保存。
- [ ] 运行本任务四套测试；比较修改前后相同输入的树、相关布局和测试内复制计数，避免因新 helper 反复读取大状态。
- [ ] 提交 `refactor: make the notes editor flow explicit`。这里的完成条件是完整编辑流程清楚且保持行为，不是 Notes 全量换用新 DSL。

## Task 8：简化 CRUD 页面选择并验证模板兼容

**Files:** 修改 `src/leaf/templates/scaffold/home_page.nim`、`src/leaf/templates/scaffold/model_home_page.nim`、`docs/scaffolding.md`；扩展 `tests/nim/test_scaffold.nim`、`tests/nim/test_scaffold_model.nim`。回归模板、布局、主题、拒绝、Model 和 Android scaffold 测试。

**Interfaces:** service 模板的 `definition*(database: storage.Database): ComponentPageDefinition`、Model 模板的 `definition*(): ComponentPageDefinition` 均不变。两者内部改用 `defineComponent[string, State[HomeState]]`；init/render 的页面参数为 string；build 将现有 view 原样传给 component。保留各自组件身份 ScaffoldHomePage 与 ScaffoldModelHomePage。

- [ ] 为两种生成路径分别补页面行为测试：index/search/settings 分别到正确视图，切换后共享 HomeState 按现有契约保留；非法 view 不再悄悄映射成 index，而是抛明确 UiError。该拒绝是本任务明确的行为收紧。
- [ ] 两个模板均移除 view 名称→0/1/2→视图的双重映射，render 直接 case 页面名称；保持 init、snapshotHome、各自持久化方式和路由定义。
- [ ] 用实际生成项目运行添加任务、搜索、设置、数据库重开和拒绝回滚。测试文件：`test_scaffold.nim`、`test_scaffold_rejection.nim`、`test_scaffold_layout.nim`、`test_scaffold_theme.nim`、`test_scaffold_model.nim`、`test_android_scaffold.nim`、`test_tooling.nim`。
- [ ] 不重写 `tests/fixtures/scaffold_v1/`：它验证历史项目升级。检查模板消费者和源码字符串断言，只更新依赖本次变更的当前测试预期。
- [ ] `src/leaf/templates/app.nim` 已是声明式，保持其字节内容和 `matchesMinimalTemplate` 识别集合不变。若后续确需修改 init 模板，必须另补旧模板保留文件和“不覆盖用户编辑”的迁移测试，不能隐含纳入本提交。
- [ ] 文档解释简单应用与带服务/路由页面的两种入口，避免宣称 CRUD 已全部使用 model 绑定。提交 `refactor: route scaffold views by their names`。

## Task 9：整理宏的转换流程

**Files:** 修改 `src/leaf/component_dsl.nim`；仅在新增运行时 helper 时同步 `src/leaf/components.nim`。不新增通用编译框架或批量格式化工具。

**Interfaces:** 保留 lower 的现有参数与语义。建议只提取两项私有 helper：`normalizeButtonAction(node: NimNode): NimNode`（无须改写时返回原节点）和 `lowerManagedWrite(node, ctx: NimNode, slots: Bindings, shadow: HashSet[string], event, insideCanvas: bool): NimNode`（非匹配节点返回 nil）。两者均保持用户节点行号。

- [ ] 先运行任务 1—4 的语义、诊断和组合测试，确认基线通过。
- [ ] 提取按钮动作与属性分类，保留仅在非事件、非 Canvas 的 button 分支使用的条件，避免再次递归时重复包装动作。
- [ ] 提取完整的受管理写入判断：普通赋值、复合赋值、字段/下标拒绝、prop 和 animation 只读检查、事件限制；沿用现有判断顺序。
- [ ] 只整理触及函数的空格、换行和命名；不混入优化、公开 API 变化或新的状态语义。
- [ ] 运行 `test_component_dsl.nim`、`test_declarative_components.nim`、`test_component_diagnostics.nim`、`test_component_view.nim`、`test_canvas_dsl.nim`、`test_animation_dsl.nim`、`test_canvas_transition_dsl.nim` 和编译兼容测试。
- [ ] 比较 Counter/Booking 的正常行为、失败位置和结构计数，提交 `refactor: clarify declarative lowering stages`。

## Task 10：集成、性能与原生验收

**Files:** 新建 `docs/superpowers/reviews/2026-11-21-code-clarity-verification.md`，记录实际执行日期、提交身份和结论；仅在有新证据时更新相关示例文档。日期为方案标识，不冒充实际验证日期。

**Interfaces:** 不新增产品 API；验收既有应用入口、测试 runner、性能报告 schema 和 Windows 原生测试。

- [ ] 执行全量共享测试，保存退出码和失败日志；历史失败单独记录，不能通过删除测试或放宽要求掩盖。
- [ ] 重复任务 5 的命令，输出改到 `target/clarity/after/`。before/after 分别经过 verifier；相同输入下比较 renders、host 更新、ops、snapshotExports、分配计数与复制计数。出现增长先解释并复现，未解释的增长不放行。耗时记录 p50/p95，不设无基线的绝对 FPS 或毫秒承诺。
- [ ] 保留相同机器、编译器和参数的编译耗时记录；冷缓存和热缓存分开记录。发生明显差异时重复采样定位，不用一次计时决定好坏。
- [ ] 复用 `examples/component_tasks.nim` 及 `test_component_tasks.nim`、`test_component_task_delivery.nim`、`test_component_task_retention.nim`、`test_component_task_faults.nim` 验证加载/失败/重试、离开取消和过期结果不覆盖新状态。文档链接现有异步示例，不新增生命周期语法。
- [ ] 在 Windows x64 执行 `nim c -r --out:target/nim/test_win32.exe scripts/test_win32.nim`；重点检查 `tests/windows/test_win32_input.nim`、`test_component_host.nim` 的关联行为。只有真实 Windows 执行结果算原生通过。
- [ ] 使用现有 CLI 构建方式启动 Counter、Booking、Notes，验证姓名回车提交、禁用状态、多行 Enter 换行、中文 IME、切换笔记焦点/选择/resetToken、保存失败恢复；在 100%、150%、200% DPI 检查关键输入与按钮。沿用现有 DPI 感知构建方式，不修改宿主全局 DPI 设置。
- [ ] Android 若有现成工具链，沿用已有 Booking 构建路径做兼容编译；无设备测试明确写 NotRun。Linux/macOS 不声明新增 GUI 支持。
- [ ] 独立审阅最终 diff，检查范围、错误处理、快照和副作用边界；报告逐项列 Passed/Failed/NotRun。共享检查通过但 Windows 未完成时，只交付受限切片，不勾选整体验收。
- [ ] 提交验证记录，消息 `docs: record code clarity verification`。最终说明实际收益与剩余限制，不把计划中的测试写成已经通过。

## 停止扩大范围的规则

- 测量未发现成本问题，就保留现有运行时；不得为“可能更快”添加缓存。
- 使用现有低层 API 能清楚表达复杂业务，就保留该边界；不强制每个文件都出现 component 宏。
- 新发现的真实缺陷先独立复现、定位、修复，再恢复原任务；超出当前模块的架构变化另写设计。
- 历史数据、旧项目模板和真实原生输入属于必须保护的兼容面，不能作为风格整理的代价。

## 交付物与验收摘要

交付包含：更完整的 textField、可组合且冲突明确的样式、可解释的状态与诊断、可重复组件的测试示例、Counter/Booking 样板、Notes 编辑流程整理、按名称选择视图的 CRUD 模板、较易读的宏实现，以及真实验证记录。

每项收益都对应可检查的证据。公开新 API 仅限 textField 追加参数；其余优先通过既有接口、内部整理和文档完成。预计 10 个可独立审阅的任务，不按未经验证的工期承诺完成日期。
