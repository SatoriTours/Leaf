# Leaf UI 架构

**应用用 Nim 描述界面和行为，Leaf 定义更新协议，各平台实现控件。** 例如，[书架](../examples/bookshelf/main.nim)只写一次搜索逻辑；输入框和结果列表分别由 Windows 的 Win32、Linux 的 GTK 4 或 Android Views 呈现。

## 谁负责什么

应用代码默认只依赖 `import leaf`。这个入口提供组件声明、`app`、`run` 和常用控件。运行时构造器 `componentApplication` 属于进阶层，只有显式 `import leaf/components` 才会导入。这样平台适配和框架测试可以使用完整能力，普通应用保持短小稳定。Runtime 统一拥有已接受版本、驱动和可选宿主钩子，候选 Runtime 不携带这些钩子，避免提交阶段误用已安装回调。Runtime 关闭先停止新工作，再在普通 UI 边界释放延迟资源，业务回调和平台清理共用这条边界。

| 层 | 职责 |
| --- | --- |
| 应用与[运行时](../src/leaf/managed_runtime.nim) | 应用定义组件、状态和事件回调；运行时管理组件身份、生命周期，支持局部重算。 |
| [共享宿主协议](../src/leaf/host_protocol.nim) | 用 `HostBatch` 描述创建、更新、移除节点及调整子节点顺序。跨边界传句柄和属性，不传业务回调、节点引用或平台对象。 |
| [后端接口](../src/leaf/backend.nim)与[平台实现](../src/leaf/backends/) | 后端声明支持哪些能力；[适配器](../src/leaf/native_host_adapter.nim)把宿主增量转为 `UpdateBatch`。平台实现负责更新控件，并把用户输入送回运行时。 |

## 一次输入如何更新界面

以书架搜索为例：平台上报输入 → 业务回调更新搜索词 → 运行时计算列表差异 → 后端准备并应用更新 → 成功后运行时才接受新状态和版本。普通更新不传整棵树。

原生后端统一由 [`HostSession`](../src/leaf/host_session.nim) 提交。托管组件直接提供增量，并自行管理列表视口。自定义 `RuntimeDriver` 提供快照时，原生会话按稳定键恢复列表视口，严格校验快照属性后生成同一种增量。直接调用 `attachHostSession` 的通用宿主仍默认使用 `hostCompatible`。

原生适配器维护已接受的控件和 ID 映射。后端实现 `acceptedDelta` 时仅接收增量通知。只有未实现它的旧后端才通过 `accepted` 接收完整映射。

运行时的 `CommitMap` 事务工具把校验和发布分成 `validatePrepared` 与 `publishValidated` 两步。发布阶段只处理已经准备好的容量和退役槽位，不提供额外的公开转发接口。`finishPublished` 在整笔事务接受后释放退役值，`discardPrepared` 用于候选失败回滚。

`render` 只读。必需的布局或交互不受支持时，准备阶段拒绝更新；仅装饰可在兼容模式下降级并报告原因。如果应用更新时部分控件已改变，宿主尝试恢复到上次接受的界面；这不会回滚文件或数据库写入。

Windows 默认入口在首次挂载前校验整棵树。挂载后，运行时严格校验新增和变化的节点，不再为每次更新导出完整快照。没有控件操作和子节点排序变化时，Win32 可跳过原生控件更新，仍提交回调和版本。自定义宿主显式安装的快照校验器仍按原约定运行。

## 平台边界

同一接口不等于各端功能齐全。Windows、Linux 和 Android 可使用[同源书架](../examples/bookshelf/README.md)；[macOS AppKit](native-macos-validation.md) 和 [iOS 模拟器 UIKit](native-ios-validation.md) 提供基础容器、文本和按钮。浏览器后端操作 [DOM](../src/leaf/backends/browser_dom.nim)，headless 只检查逻辑，不证明窗口或交互可用。

新增平台时，保留应用和共享协议，实现目标平台的启动、控件更新与事件回传，只声明实际支持的能力。具体组件看[逐项支持记录](ui/component-gallery/README.md)，发布与打包范围看[项目首页](../README.md)和[打包文档](packaging.md)。
