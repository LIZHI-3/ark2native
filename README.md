# ark2native：H5GG 轻量原生插件

这个方案不需要 h5frida / Frida gadget。只编译一个很小的 `ark2native.dylib`，通过 H5GG 的 `loadPlugin` 加载。

## 文件

- `Tweak.mm`：插件源码，导出 `ping`、`suicide`、`teleport(x,y,z)`、`consoleCommand(cmd)`
- `Makefile`：Theos 构建文件
- `ark2native_test.html`：H5GG 测试页

## 编译

在带 Theos 的 macOS / iOS 设备上：

```sh
make clean
make
```

生成 `ark2native.dylib`。不同 Theos 版本输出目录可能不同，常见位置：

```text
.theos/obj/ark2native.dylib
.theos/obj/debug/ark2native.dylib
```

## 安装（TrollStore / TrollFools）

TrollStore 设备不需要重签名 IPA。直接使用 **TrollFools** 注入：

1. 把编译好的 `ark2native.dylib` 传到手机“文件”里；
2. 打开 TrollFools；
3. 选择已安装的 ARK；
4. 点“注入”，选择 `ark2native.dylib`；
5. 完全杀掉 ARK 再重新打开。

你已经用 TrollFools 注入过 H5GG 的话，可以继续给同一个 ARK 追加注入 `ark2native.dylib`。

如果 H5GG 的 `loadPlugin("Ark2Native", "ark2native.dylib")` 找不到插件，在测试页的“加载/重载插件”输入框里把它改成 TrollFools 实际存放 dylib 的绝对路径。`loadPlugin` 的第二个参数只要包含 `/` 就会按绝对/相对路径直接 dlopen。

也可以手动放进 `.app`：

```text
/var/containers/Bundle/Application/<ARK的UUID>/ShooterGame.app/ark2native.dylib
```

## 使用

H5GG 加载 `ark2native_test.html`，页面会自动调用：

```js
var Ark2Native = h5gg.loadPlugin("Ark2Native", "ark2native.dylib");
```

然后测试：

```js
Ark2Native.ping()
Ark2Native.suicide()
Ark2Native.teleport(x, y, z)
Ark2Native.consoleCommand("AddExperience 500")
```

## 原生操作面板（2026-12-20 新增）

`Tweak.mm` 已扩展一个通用动作导出：

```js
Ark2Native.ops("reviveactor", "0x11fde0000")
Ark2Native.ops("requestimplant", "0x11fde0000")
Ark2Native.ops("claimdino", "0x11fde0000")
Ark2Native.ops("destroystructure", "0x12c735c00")
Ark2Native.ops("unclaimdino", "0x11fde0000")
Ark2Native.ops("unlocknotes", "")
```

可用的 action：

- 恐龙：`reviveactor`（对指定 actor 发 `ServerResurrectDino`）、`requestimplant`（拔芯片/标记芯片）、`claimdino`（强制认领，原生 Claim 相同流程）、`unclaimdino`（取消认领/尝试偷取）、`requestdino`
- 建筑：`destroystructure`（秒拆，`FunctionCall::DestroyStructure`）、`pickupstructure`、`openinventory`、`stealitems`
- 全局：`unlocknotes`（解锁全部图鉴/笔记）、`revive`（HUD 当前目标复活）、`suicide`、`relog`、`dropitems`、`requestitems`、`oneclickpve` 等
- 玩家：`teleporttoplayer`（传 actor 指针）、`teleport(x,y,z)`（SPI 命令）

`ark2_toolkit_ops.html` 是带「操作」页的 H5GG 面板副本（基于 v67）：

1. 把 `ark2native.dylib` 和 `ark2_toolkit_ops.html` 放到手机 Documents 或游戏 .app；
2. H5GG 加载 `ark2_toolkit_ops.html`；
3. 切到「操作」页，默认会自动尝试 `h5gg.loadPlugin("Ark2Native", "ark2native.dylib")`；失败就在输入框填绝对路径再点「加载插件」；
4. 选「最近目标」或「当前瞄准目标」，再点恐龙/建筑/玩家按钮。

注意：

- `h5gg.loadPlugin` 的相对文件名不一定会搜索 Documents；如果面板显示「加载失败 ark2native.dylib」，请把插件路径改成实际的绝对路径，例如 `/var/containers/Bundle/Application/<ARK的UUID>/ShooterGame.app/ark2native.dylib`。面板也会自动尝试与 HTML 同目录、以及 `/var/mobile/Documents/` 下的 `ark2native.dylib`。
- 路径里的 `<`、`>` 只是占位说明，不能原样保留；新版面板会自动剥离这两个符号和引号。例如应填 `/var/containers/Bundle/Application/CC09AA30-8CBA-448E-9D4B-62D29AFD7188/ShooterGame.app/ark2native.dylib`（不带尖括号）。
- 2026-12-20 00:47 之前编译出的旧 `ark2native.dylib` 只有 `ping/suicide/teleport/consoleCommand`，没有 `ops`。面板检测到缺少 `ops` 会提示「插件是旧版」，必须用更新后的 `Tweak.mm` 重新编译替换。
- **必须使用带 `LC_CODE_SIGNATURE` 的 ad-hoc 签名版**：旧编译产物 57,664 字节是 `.theos/obj` 里的未签名中间文件，`dlopen`/`h5gg.loadPlugin` 在 iOS 上会失败（即使路径与权限正确）。本包内 `ark2native.dylib` 已用 rcodesign 做 ad-hoc 签名，大小 62,528 字节，SHA-256 `138e7ccccf859a0664d9503d6e4bc4f029b9a0692f7ba453af3c9f36ed5a96005`，带有 `LC_CODE_SIGNATURE (56384, 6144)`。GitHub Actions 工作流也已修复：优先取 `.theos/_/Library/MobileSubstrate/DynamicLibraries/ark2native.dylib`，并在需要时执行 `ldid -S`。
- 目标栏只显示可操作目标（恐龙/建筑/玩家）；ESP 中的补给箱、洞穴、资源、经验箱等会继续显示，但不会作为操作目标，也不会抢走「最近/瞄准目标」的选中项。
- **TrollStore / TrollFools 设备**：如果 `h5gg.loadPlugin` 对 Documents 或 .app 中的文件仍返回失败，最稳的做法是像注入 H5GG 一样，用 TrollFools 把 `ark2native.dylib` 直接追加注入到 ARK。重启 ARK 后，`Ark2Native` 类已经在进程里，再在面板填 `.app` 内该 dylib 的当前绝对路径点「加载插件」；H5GG 的 `dlopen` 会命中已加载镜像。`ark2native.dylib` 需要是可加载的 ad-hoc 签名版（本包中的 62,528 字节版本）。
- H5GG 的 `loadPlugin` 失败时会区分：`loadPlugin cannot find file!`（路径不存在/不可读）、`loadPlugin dlerror:...`（文件存在但 dlopen 失败，通常是签名/权限）、`loadPlugin cannot find NSClass!`（签名加载成功但找不到 `Ark2Native` 类）。把 H5GG 弹出的这条原文发回来可继续精确定位。

说明：

- 目标扫描与 ESP 使用同一套 World/Actors/相机链；操作页会额外扫描附近 **一般建筑**（ESP 本身不绘制它们），恐龙/玩家/建筑全部来自实时 actor 表。
- 每个按钮只是把原生 FunctionCall 动作排入游戏 FunctionQueue，是否生效由游戏服务器权限/距离校验决定；首次建议在私人/单机存档测试。
- `reviveactor` 通过 dino actor+0xAE0 的 DinoID 发 `ServerResurrectDino`，比 `revive` 的 HUD 当前目标更可控；若目标不是恐龙会提示。

### 用 Hook 发现更多命令

`sandbox/h5frida/ark2_native_rpc_ops.js` 是带 `Interceptor.attach(FunctionCall::ProcessEventCall)` 的 Frida 脚本（同样导出 `ops`、`consoleCommand`、`teleport`、`discoveredCommands`、`clearDiscoveredCommands`）。在 h5frida 测试页加载后，`discoveredCommands()` 会返回已捕获的 `Server*`/`Flag*` 事件名与调用次数，用于继续扩展面板。

目前从 dylib 的 UTF-32 事件名表静态整理的 `Server*`/`Flag*` 事件包括：

`ServerMultiUse`、`ServerResurrectDino`、`FlagDinoForImplantReturn`、`ServerTryUnclaimDino`、`ServerTeleportToPlayerLocation`、`ServerCheat`、`ServerRequestDino`、`ServerTransferToRemoteInventory`、`ServerUnlockPerMapExplorerNote`、`ServerCallAggressive`、`ServerSendChatMessage`、`ServerBanTribe`、`ServerTribeRequestNewAlliance`、`ServerSuicide`、`ServerSaveData`、`ServerRequestInventoryUseItem`、`ServerRequestActorItems`、`ServerRequestDungeonAccess`、`ServerDownloadDungeon`、`ServerStartDungeonTeleport`、`ServerNotifyShot`、`ServerGodConsoleCommandThree`、`ServerRequestRespawnAtPoint`、`ServerFireBallistaProjectile`、`ServerFireProjectileEx`、`ServerDropFromRemoteInventory`、`ServerGiveFists`、`ServerGetAlivePlayerConnectedData`。

运行时 Hook 会捕获实际调用（包括玩家点击/游戏自身触发的），从而区分哪些命令在当前服务器确实被使用。

## 原理

插件在进程内找到已加载的 `最新_免卡密_界面优化_修复版.dylib` 模块基址，然后按偏移调用：

```text
FunctionCall::Suicide                         +0x1f178
FunctionCall::ExecuteConsoleCommand           +0x1e5fc
FunctionCall singleton pointer slot          +0x606b80
FunctionCall::getInstance instance           +0x5f0828
```

`teleport` 会调用 `ExecuteConsoleCommand("SPI X Y Z 0")`，和原生 dylib 的“传送至该点”相同。

## 失败时

`ping` 会检查两个函数入口字节。如果返回：

```text
ERROR: ARK2 native dylib not found
```

说明模块名不包含 `最新`、`免卡密`、`界面优化`、`修复版`，或那个 dylib 没有被加载。把日志/注入文件名发我。

如果返回：

```text
ERROR: dylib version mismatch
```

说明当前 dylib 版本和这次分析的不同，需要重新拿偏移。

## 没有 Mac / Theos：用 GitHub Actions 自动编译

工程里已经附带了 `.github/workflows/build-ark2native.yml`。

1. 在 GitHub 新建一个仓库（建议 public，Actions 可用）；
2. 把本目录里的全部文件上传到仓库根目录，保持 `Tweak.mm`、`Makefile` 和 `.github/workflows/build-ark2native.yml` 的相对位置；
3. 打开仓库的 **Actions** 页面，选择 **Build ark2native**；
4. 点 **Run workflow**；
5. 等任务完成后，在页面底部的 **Artifacts** 里下载 `ark2native-build`；
6. 解压后得到 `ark2native.dylib`，用 TrollFools 注入 ARK。

你也可以把本目录打包成 zip 上传后，在 GitHub Actions 里运行；不要漏掉隐藏的 `.github` 目录。
