# ARK2 原生操作面板 / 目标操作实现报告

## 结论

能做，而且不需要重写游戏逻辑：工作的 dylib 已经自带这些 `FunctionCall` 方法。本次把它们通过 `Ark2Native` 插件按「目标 actor 指针」暴露出来，并做了一个带「操作」页的 H5GG 面板副本：`ark2_toolkit_ops.html`。

本机是 Windows、没有 Theos / iPhoneOS SDK，Native 插件源码在 GitHub Actions 编译；之后用 rcodesign 对编译产物做 ad-hoc 签名，得到可交付的 `ark2native.dylib`（62,528 字节，含 `LC_CODE_SIGNATURE`）。H5GG HTML / JS 已通过 Node + jsdom 冒烟测试。真机仍需验证。

## 目标动作映射

| 面板按钮 | action | dylib 方法 / 偏移 | 实际发送的原生事件 | 说明 |
| --- | --- | --- | --- | --- |
| 复活选中恐龙 | `reviveactor` | 复刻 `ReviveDinosaur` 工作线程；`ServerResurrectDino` 名表 `0x305d50` | `ServerResurrectDino`，参数为目标 `actor+0xAE0` 的 DinoID | 比原按钮更可控，不依赖游戏当前 HUD 目标 |
| 复活恐龙（HUD目标） | `revive` | `FunctionCall::ReviveDinosaur` `0x1d6a0` | 原函数的 `ServerResurrectDino` | 保留原菜单行为 |
| 拔芯片 | `requestimplant` | `FunctionCall::RequestImplant(Pa)` `0x1c190` | `FlagDinoForImplantReturn` | 选中恐龙 actor 直接传入 |
| 强制认领 | `claimdino` | `PVEDestruction` 内部 Claim 辅助 `0x41c9c` | `ServerMultiUse`（参数 {actor, 122, -1...}） | 和原菜单 Claim 按钮同一路径 |
| 偷取恐龙 | `unclaimdino` | `FunctionCall::UnclaimDino(Pa)` `0x1c2e4` | `ServerTryUnclaimDino` | 原 `StealAimedDino` 最终也是调它；现在可指定任意选中恐龙 |
| 秒拆建筑 | `destroystructure` | `FunctionCall::DestroyStructure(Pa)` `0x1ffa4` | `ServerMultiUse`（参数 {actor, 201, ...}） | 选中建筑 actor 直接传入 |
| 拾取建筑 | `pickupstructure` | `FunctionCall::PickupStructure(Pa)` `0x1fe34` | `ServerMultiUse`（参数 {actor, 204, ...}） | 同上 |
| 解锁全部图鉴/笔记 | `unlocknotes` | `FunctionCall::UnlockAllNotes` `0x1ccb8` | 原函数内部事件 | 无目标参数 |
| 玩家传送到选中目标坐标 | `teleport` | `ExecuteConsoleCommand("SPI X Y Z 0")` `0x1e5fc` | `ServerCheat` | 使用 ESP/操作目标 world 坐标 |
| 玩家传送到选中玩家 | `teleporttoplayer` | `FunctionCall::TeleportToPlayerLocation(long)` `0x1eaf0` | `ServerTeleportToPlayerLocation` | 传 actor 指针，具体参数类型需真机确认 |
| 打开容器 / 偷物品 | `openinventory` / `stealitems` | `OpenInventory(Pa)` `0x1fc7c` / `StealItems(Pa)` `0x1a960` | 原函数内部事件 | 选中建筑/容器 actor |

其它已暴露动作：`dropitems`、`requestitems`、`whistleaggro`、`oneclickpve`、`gowhiteplatform`、`mountclosestballista`、`relog`、`unclaimenemymultiseat`、`requestdino`、`transferitems`、`bedteleport`。

## 目标选择

在 `ark2_toolkit_ops.html` 的「操作」页：

- `scanOpsTargets()` 读取同一套 `legacy+0x51a530 -> World -> Level -> Actors` 与相机链；
- 目标类型：
  - 玩家：`PlayerPawn|PlayerCharacter`（排除本地玩家）
  - 恐龙：`_Character_BP`（带 TamedName / TargetingTeam 信息）
  - 建筑：额外扫描 `Wall_/Floor_/Ceiling_/Door/.../Turret/Vault/Bed/...`，包括普通建筑；ESP 原列表不绘制普通建筑，操作页单独扫描
- 「最近目标」用与 ESP 相同的最近距离；
- 「当前瞄准目标」在 `drawFrame` 中按目标投影框中心到屏幕中心（准星）的像素距离选最小者；同时保存 `ark2Toolkit.getNearestTarget()`、`getAimedTarget()`、`getOpsSelection()` 供外部调用。

## Hook 发现更多命令

`sandbox/h5frida/ark2_native_rpc_ops.js`（也在 `ark2native` 包里）用 Frida：

```js
Interceptor.attach(base.add(0x1a758), { onEnter(args) { ... } })
```

- `0x1a758` = `FunctionCall::ProcessEventCall`；
- 读取 `x2` 指向的 UTF-32 事件名（如 `ServerResurrectDino`、`ServerMultiUse`、`ServerCheat`），统计调用次数；
- `discoveredCommands()` 返回 JSON：`{events:[{name,count}], sentCommands:[...]}`；
- `clearDiscoveredCommands()` 清空。

从 dylib 静态事件表已确认存在 28 个 `Server*`/`Flag*` 事件名（完整列表见 README）。把游戏里实际点的功能交给 Hook 捕获，就能知道当前服务器实际会用到哪些命令。

## 验证

- `node` 语法检查：`ark2_toolkit_ops.html` 内嵌脚本、`ark2_native_rpc_ops.js` 均通过；
- jsdom 冒烟测试 `sandbox/ark2_h5gg/tests/ops_smoke_test.cjs` 通过：32 个功能、绘制/自动追踪、新操作页加载 mock 插件、目标 actor 传递、恐龙/建筑/全局动作、控制台命令、传送、Hook 发现结果显示；
- Native 插件 `Tweak.mm` 已由 GitHub Actions 编译；旧产物（57,664 字节）缺少 `LC_CODE_SIGNATURE`，已用 rcodesign 补 ad-hoc 签名，新产物 62,528 字节。

## 真机反馈修复（2026-12-20 01:33）

- 截图显示「加载失败 ark2native.dylib」：`h5gg.loadPlugin` 不会在 Documents 自动搜索该相对文件名。面板现在会自动尝试 参数原值 → HTML 同目录 → `/var/mobile/Documents/`；仍失败时请填 `.app` 内完整绝对路径。
- 00:47 编译出的旧 `ark2native.dylib` 只有旧导出（无 `ops`）；面板检测到缺少 `ops` 会明确提示需要重新编译新 `Tweak.mm`，不会假装已连接。
- 截图里「最近/当前瞄准目标」被选成了补给箱 `crate`：操作目标现在只接受恐龙/建筑/玩家（vault/bed 也归为建筑）；补给箱、洞穴、资源、经验箱等不参与操作目标选择，也不会挡住可操作目标。
- 02:02 截图里的路径带了占位符尖括号 `<CC09AA30-...>`，`dlopen` 会按字面路径查找而失败。面板现在自动去掉 `<`、`>` 和引号；正确路径是 `/var/containers/Bundle/Application/CC09AA30-8CBA-448E-9D4B-62D29AFD7188/ShooterGame.app/ark2native.dylib`。
- 13:16/13:27 反馈两个路径都放了仍「加载失败」：检查旧 57,664 字节插件发现 **没有 LC_CODE_SIGNATURE**（GitHub 工作流取了 `.theos/obj` 未签名中间文件）。已改用 rcodesign ad-hoc 签名版（62,528 字节，SHA-256 `138e7ccccf859a0664d9503d6e4bc4f029b9a0692f7ba453af3c9f36ed5a96005`），并修复工作流优先取 `.theos/_/...` 签名产物、缺签名时 `ldid -S`。
