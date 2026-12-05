# Nim 多模块资源项目

入口 `src/main.nim` 调用 `src/app.nim`。Add 通过 State 更新计数；`asset("message.txt")` 从项目或包内的 `assets/` 读取同一份消息。

从仓库根目录编译 CLI，再切换到包含 `leaf.json` 的示例目录（已安装 CLI 时可直接在示例目录使用 `leaf`）：

```sh
nim c -d:release --out:target/nim/leaf src/leaf_cli.nim
cd examples/project
../../target/nim/leaf --headless
../../target/nim/leaf --headless --click add --click add
```

两次运行的 JSON 应分别显示 `Count: 0` 和 `Count: 2`，消息不变。

Windows x64 上，在同一示例目录用 `../../target/nim/leaf.exe pack --target windows --output dist` 生成 ZIP；解压后从 `bin/` 启动应用。Linux 可做上述 headless 验证，不支持桌面打包。详见[打包说明](../../docs/packaging.md)。
