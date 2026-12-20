## Separate entry: the approved standalone account settings page stays unchanged.
import leaf
import ./catalog_view
quit run(app(catalogDescription(), title = "Leaf — 标准组件目录", width = 760, height = 700)
  .withNativeTheme(shadcnLight))
