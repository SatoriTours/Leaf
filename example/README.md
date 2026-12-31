# 七页业务示例源（尚未迁移原生展示）

[文档首页](../docs/README.md) · [当前 Windows 原生表单](../examples/native_forms/README.md)

这里保留看板、报表、聊天、行情、设置与注册等页面及业务回归。数据均为本地模拟；**这些页面尚未作为 Windows 原生展示应用验收**，不能把历史自绘截图当作当前系统原生界面。

## 无窗口检查

在仓库根目录：

```sh
nim c -d:leafHeadlessOnly -r example/main.nim --check
nim c -r --path:src tests/nim/test_gallery.nim
```

旧窗口自动化与截图已退出当前展示入口，不再要求渲染桥接库。

## 仍可参考什么

- 页面自己的类型化 State 和路由切换。
- 表单验证、任务流转、过滤、排序与分页。
- 按需列表和稳定业务标识。
- 业务逻辑 headless 回归与运行时基准。

## 高频更新说明

- 行情：可见 K 线按 16 根分桶，外层按全局最高/最低分配上下留白，内层统一使用全局价格比例、1px 最小实体和精确 x/宽度；成交量颜色与标的随快照更新，全部几何来自纯数据单次 State 更新。
- 报表：静态标题/控件/搜索/筛选/表头/指标卡/分页使用 memo，图表柱子省略空标签包装，快照包含每日/地区聚合；列表使用公开声明式 `list` DSL，筛选、刷新和分页回退统一归一化选择结果。
- 聊天：会话列表、操作栏、线程头、输入区和详情静态部分使用 memo，虚拟列表源缓存随快照提交，群广播只触发一次 State 更新；控件 key、业务数据、草稿/未读状态和页面外观保持不变。

`benchmarks/gallery.nim` 对三个应用场景各预热 100 次、再跑 9 轮每轮 100 次 `dispatch`（含报表/聊天的可见行 `materialize`），输出每轮总耗时与运行时统计；只测 Nim 事件、render、验证和可见行构建，不包含系统控件测量、绘制、输入法或 FPS。要运行当前 Windows UI，请从[原生表单](../examples/native_forms/README.md)或[SQLite 列表](../examples/native_list/README.md)开始。
