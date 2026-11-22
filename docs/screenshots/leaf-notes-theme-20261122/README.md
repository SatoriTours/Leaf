# Leaf Notes · Windows 实窗截图（2026-11-22）

Windows 11 x64、96 DPI（100% 缩放）。Notes 主图来自分别以浅色和深色启动的全新 `--demo`，未改动七篇示例。窄窗图使用同一构建进入阅读和编辑；共享组件图来自本批 `WorkbenchComponents.exe`。PNG 为实际窗口边框范围内的原图，未放大、修图或移除水印；不是浏览器设计稿。

- 产品源码清单 SHA-256：`214334e0d2a6c971901fdf0dcba49a0cab89228b1034611f65e433c56f30418a`
- Windows 构建输入清单 SHA-256（310 项）：`9d00b785fa86adc38e0ccbbb6b5941ccfce9d74cff2f13a0767401e181242079`
- `LeafNotes.exe` SHA-256：`3011998f607c09ce5861d3b53026e8f31458cfa86223f0d8f463b104681dade4`
- `WorkbenchComponents.exe` SHA-256：`0aa011d37d93eeb0bae6f08c9bb248492da7efaff3ea13f689d358f2aea9049f`

| 图片 | 采集原文件 | 客户区（DIP） | 原图（px） | PNG SHA-256 |
| --- | --- | --- | --- | --- |
| [notes-light.png](notes-light.png) | `visuals-light.png`（浅色默认阅读） | 1184×776 | 1186×808 | `ed0ae5008745fa08aa623d2ec88aef1678ef0b57728c459dba70c22dbc54f66d` |
| [notes-dark.png](notes-dark.png) | `visuals-dark.png`（深色默认阅读） | 1184×776 | 1186×808 | `8ba1512e9b503c1dfc63f4bcde42a7f76f4fa55d267ba43dec0b2a75f1b8d604` |
| [components-light.png](components-light.png) | `visuals-components-light.png`（浅色共享组件代表页） | 520×620 | 522×652 | `3bc7dab8e74413826c2767c1f4a25f7e13b1b3f74aa50e6f7e02aa80d1ef1e6d` |
| [components-dark.png](components-dark.png) | `visuals-components-dark.png`（深色共享组件代表页） | 520×620 | 522×652 | `0749453b354bfc98c8fc5ebf9142735512d24fba71f8a18de8ec7a99cde4ff2d` |
| [notes-dark-reading-600.png](notes-dark-reading-600.png) | `workbench-dark-narrow-600.png`（深色窄窗阅读） | 600×776 | 602×808 | `4e08d84561472d4d81d3b8dd3a7a016d2bebc741c39d271b9b7e58d9f6e8b8a2` |
| [notes-dark-editing-600.png](notes-dark-editing-600.png) | `workbench-dark-edit-600.png`（深色窄窗编辑） | 600×776 | 602×808 | `add14333d532f19f76ffbab3799e4ccc150e36f9f66e991bac3ab0ba155ba14f` |

本批通过 96 DPI 的独立实窗验收：浅色和深色阅读、窄窗读写、原生键盘滚动、保存和重开、筛选后保存及收藏／归档／恢复。截图展示界面状态；工作流和 SQLite 持久化由同一构建的实窗测试另行验证。

未验证非 96 DPI、混合缩放、高对比、中文输入法、触摸或读屏器。真实 Tab 可进入长文阅读区，但 Windows 内建 UI Automation 未将该控件报告为可键盘聚焦；这不代表通过了辅助技术验收。
