# 构建与资源生成

当前提供 [109 个生产源的离线 CLI 与配方](../workstreams/current-mc-full-source-builder/README.zh-CN.md)，所有编译依赖由使用者自供。该通用入口已完成源码审阅，本轮尚未执行；既有私有完整源编译成功与新 CLI／全新环境验证分开记录，不声称整个历史 JAR 字节重现。

仓库保留基础快照与后续源码增量。根目录下的某个旧组件不能单独代表当前整合候选；构建前先看 [当前状态](STATUS.md) 及所选 `workstreams` 的适用基线。当前实机为候选 131，候选 136 已封包并批准正常更新。完整 MC 专用构建已实际编译 109 个生产源并生成 197 个项目 class；便携 CLI、全部构件的一次统一源码重建与另一用户的新环境验证仍待完成。

## Minecraft 模块

当前 MC 10.12 完整生产源以 [资源世界模块](../workstreams/survival-resource-realm) 为基线，随后合入普通聊天与 [断线窗口线程修复](../workstreams/mc-disconnect-window-thread)。本次实际编译全部 106 个生产 Java 源，生成 178 个项目 class，未复用旧项目字节码。当前瞄准和模式保持版本的全部 106 个生产源、源码归档与实际构建哈希见 [世界切换修补的完整源码](../workstreams/native-view-mode-and-region-reuse)。其他阶段的变化摘要见各模块 `SOURCE.json`。下面的 10.10 及更早入口属于历史构建。

当前 10.10 提供 [完整生产源的一次构建入口](../workstreams/current-mc10-10-source-build/README.md)。它直接编译全部 100 个生产 Java 源，两个历史 debug profile 各生成 168 个新 class，选用 168 个并按原元数据组成 173 条目的 JAR；本机实际输出 SHA-256 与现用 10.10 一致，旧项目 class 复用为 0。入口不接受旧项目 JAR 或预编译输出，合法 JDK、Minecraft/Fabric 和 WebSocket 依赖仍由用户提供。下面的 10.6–10.7 入口保留用于历史重建。

Java 源码位于 `palcraft/mc`。使用 JDK 25 和对应的 Gradle/Fabric 依赖构建；游戏版本与依赖版本由项目的 Gradle 文件声明。

此基础快照版本为 `0.2.0-integration.10.7-respawn`，包含基于 10.6 的六文件复活同步增量。后续 [10.9 目标区域同步](../workstreams/target-ring-centre/README.md) 和 [在线性能设置](../workstreams/live-owned-power-profile/README.md) 保留自己的源与构建记录。当前实机整合与最新公开实验组件包使用 MC 10.10。Java 编译通过不代表所有 Mixin 或玩法验收通过。

```sh
cd palcraft/mc
gradle build
```

原始 10.6 快照的 Gradle 属性仍沿用 10.5 标签，10.6 的实际成品通过两份 Java 增量和保持原 JAR 结构的装包流程生成。普通 Gradle 构建不等同于字节一致的历史成品。历史 10.6 的字节一致专用重建入口为 `player-standalone/launcher/build_mc_10_6.py`，构建配方位于 `player-standalone/build/mc10_6`。该入口已实际重现原 10.6 成品的 SHA256；它不是当前 10.7 候选的构建入口。

当前 10.7 的专用入口为 `player-standalone/launcher/build_mc_10_7.py`，相对配方和说明见 [10.7 构建指南](../player-standalone/build/mc10_7/BUILD.zh-CN.md)。公开快照为 118 个成员（原私有 119 成员中的 wrapper JAR 被排除），六个实际生产源与 11 个 class pin 保持。该公开入口已真正重新编译六份源、生成 11 个新 class，重现 F35／552361B；见 [六源编译回执](evidence/MC10.7-fresh-six-source-compile.json)。

构建基础包可使用 [完整 100 生产源入口](../player-standalone/full-mc-source/BUILD.zh-CN.md)。此入口已在本机从新编译的 168 个 class 重现 exact10.6，再衔接六源输出得到相同 10.7 产物，旧项目 class 字节复用为 0。用户仍需自行提供配方中的合法依赖；其他用户全新环境和完整项目 Gradle 构建尚未验证。

Gradle wrapper 的依赖 JAR、Minecraft/Fabric 库和游戏客户端不作为本仓库源码附件提供，使用官方依赖流程取得。

## 原生桥接

候选 65 的 [聊天输入组件](../workstreams/native-chat-routing) 提供当前完整 22 成员源码集合；本次只新编 controls 单元并复用三个与基线精确对应的原对象链接。完整四单元重建仍可按下述通用入口使用所选 source-root；本次没有把单单元增量编译标作完整重建。

当前输入组件提供 [四个编译单元的完整源码入口](../workstreams/current-native33-source-build/README.md)，接受自己的 source-root、Zig 与输出路径。四个项目对象已在本机全部新编，无旧对象输入；使用相同 DLL 输出文件名再链接后，`.text` 和除 `.buildid` 外所有段与候选 33 参考产物一致。时间戳与 build-id 不同，整文件哈希不同；不把代码段一致扩展为整文件一致或新构件已在游戏中运行。

`palcraft/native`、`palcraft/render` 和 `palcraft/ue4ss-utf8-shim` 包含作者源码；原生模块按对应构建脚本使用 Windows 工具链或 Mac 上的跨编译工具链。匹配目标游戏版本与 ABI 后再安装，不能将某次地址/签名验证扩展为所有版本兼容。

Lua 代码位于 `palcraft/client`、`palcraft/server`，后者在 Standalone 中可以通过既有客户端 Lua VM 加载权威功能。需要合法安装的 UE4SS 运行基础，许可见 `third-party/notices`。

## macOS HUD

HUD 源码位于 `mac/hud`。使用 Swift/AppKit 与系统图形框架构建，帧中继使用 Python。真实 MC 帧通过原共享文件和 PHUD/HCLK 协议传输；离线 Steam 设置不关闭本地环回网络。

公开 HUD 使用 `PALCRAFT_BRIDGE_DIR` 指定桥接目录；未设置时使用当前用户的 `~/Library/Application Support/PalCraft/bridge`。arm64 候选以 macOS 13 为最低部署目标编译，已回读 Mach-O `minos 13.0`；这不代替 macOS 13 上的实际运行验收。

```sh
cd mac/hud
nice -n 19 swiftc -O -target arm64-apple-macosx13.0 hud_overlay.swift -lz -o hud-overlay-v5-public-macos13
```

该次基础 HUD 构建的源码、二进制哈希与工具链记录见 [HUD 构建回执](evidence/HUD-v5-BUILD-macos13.json)。后续 [前台进程归属组](../workstreams/mac-owned-foreground-group/README.md)、[启动阶段](../workstreams/mac-hud-normal-starting-phase/README.md)、[在线性能设置](../workstreams/live-owned-power-profile/README.md) 与 [Mac 光标捕获](../workstreams/mac-owned-host-cursor-capture/README.md) 各自公开增量源码。候选 32 使用 HUD v8；实际 HUD 和背包像素已观察，连续鼠标回中仍未通过。请按对应基线组合，基础 v5 发布包不能代替当前构件。

## 资产生成

模型、纹理、实体姿态和材质工具位于 `tools`、`modules`、`workstreams`。从自己的合法游戏资源生成本地资源，保留原版 UV、alpha、动画与模型语义。仓库中的生成器源码可以发布，生成的商用游戏资产不能视作本仓库原创资产。

## 配置和安装

请配置自己的根目录、CrossOver bottle、游戏复制来源、后端目录、世界和玩家；不要复用别人的身份或会话。个人目标容器与基地列表由本地发现生成，`targets.lua` 为公共空模板。

原安装器、启动器和 MCP 源码已公开。便携安装候选仍在整合，使用前确认当前状态和与源码对应的构件版本，不把本仓库当作完成全部实机验收的发行包。

完整普通入口必须包含真实依赖角色：`strict-player` 发布包需要 `session_client`，启用告示牌传输时需要 `sign_text_receiver`。对应标准库模块位于 `player-standalone/multiplayer/session_client.py` 和 `player-standalone/sign-text/python/receiver.py`，由原代理动态加载，不能以空角色或关闭功能代替。

Standalone 配置从当前唯一 `minecraft_mod` 角色读取文件名与 SHA。已有三个后端副本仅在本安装记录的旧哈希与当前文件一致时更新；未管理或被改动的文件保持拒绝。一次临时目录验证已覆盖原 `Bundle` 加载、配置生成、已有后端更新和代理模块加载，见 [原入口检查](evidence/ordinary-entry-dependency-check.json)。它不代表实际认证或游戏内流程通过。

## 普通玩家 Standalone 入口

`player-standalone/launcher/install_standalone.py` 和 `player-standalone/installer/compose_standalone.py` 复用原安装器，接受自己的游戏、根目录、bottle、CrossOver 和后端参数。详见 `player-standalone/README.zh-CN.md`；公共源码树不包含它需要的游戏本体或本机生成资产。

公开源码组合规格为 `player-standalone/build/public-standalone/compose-spec.json`，绑定已发布的 macOS 13 arm64 HUD。组合器要求唯一的模组、实际会话和告示牌依赖角色；本次源码子集组合与模块加载检查见 [公开入口检查](evidence/public-standalone-source-closure-check.json)。完整基础包和游戏资产由用户在本机准备。

## 场景清理的针对性源码案例

在仓库根目录使用 Lua 5.4，可运行已公开的三个模拟场景：

```sh
lua workstreams/saved-home-shutdown-anchor/checks/check_missing_anchor.lua palcraft workstreams/saved-home-shutdown-anchor
```

这里的 `palcraft` 参数用于定位仓库内已有 JSON 库；案例加载真实源码函数，票据和保存适配器为模拟数据，不能替代游戏内正常退出验收。
