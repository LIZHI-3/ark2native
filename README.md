# ark2native：H5GG 原生插件与 ARK2 操作面板

## 包内文件

- `Tweak.mm`：H5GG 原生插件源码，导出 `ping`、`suicide`、`teleport(x,y,z)`、`consoleCommand(cmd)`、`ops(action,arg)`、`bindBase(baseHex)`。
- `ark2_toolkit_ops.html`：H5GG 操作面板，261,792 字节。加载插件后把 `getBases().legacyBase` 经 `bindBase()` 传入插件，再用 `ops(action,arg)` 调用目标动作。
- `.github/workflows/build-ark2native.yml`：GitHub Actions 工作流，macOS 15 + Xcode iPhoneOS SDK 直接编译 arm64（iOS 13.0+）并用 Apple `codesign` ad-hoc 签名，artifact 只包含新编译的 `out/ark2native.dylib`、操作面板和本说明。
- `README.md`：本说明。

压缩包内不再附带旧版 `ark2native.dylib`、测试页、Theos Makefile、Frida 脚本和旧报告。插件二进制必须以 GitHub Actions 当次运行生成的 `out/ark2native.dylib` 为准。

## 构建

1. 将 `Tweak.mm` 和 `.github/workflows/build-ark2native.yml` 放在仓库根目录的对应位置，提交到 `main`。
2. 打开仓库 **Actions → Build ark2native**，等待最新一次运行变绿；也可手动 **Run workflow**。
3. 在该次运行底部下载 artifact **`ark2native-build`**。
4. 解压后得到新编译并签名的 `out/ark2native.dylib`。

## 手机安装与加载

1. 用 TrollFools 把本次 artifact 里的 `ark2native.dylib` 注入 ARK，完全杀掉 ARK 后重开。
2. 用 artifact 里的 `ark2_toolkit_ops.html` 覆盖手机旧页面，从 H5GG 打开。
3. 打开「操作」页，点「加载插件」。

成功日志：

```text
bindBase(0x...) -> bound base=0x...
loadPlugin(...) -> module base=0x... fc=0x... actions=24
原生桥：已连接 Ark2Native · module base=0x... fc=0x... actions=24
```

`bindBase` 没出现表示手机仍在使用旧的 261,116 字节 HTML；出现 `bindBase` 但 `ping` 返回 `dylib version mismatch`，表示传入的 `legacyBase` 与插件偏移不匹配。
