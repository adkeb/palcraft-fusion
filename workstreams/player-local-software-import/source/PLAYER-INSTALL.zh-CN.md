普通玩家 Mac 离线单机候选
========================

本候选包含完整 portable base、42 项功能所需源/组件/Model4 资产与当前 MC/observer/HUD 同组构件；
仍待实机与像素验收。普通安装继续使用原 install/update/rollback/uninstall 事务。
没有作者 Saved、世界、SID、私钥、权限或日志卷。当前流程不使用 SSH、5090 或 WindowsTasks。

准备自己的正版 Palworld 文件、合法 Steam-ready CrossOver bottle、CrossOver.app，
以及自己的正常 Java25/Minecraft26.3/Fabric0.19.5 Mac 安装。本包提供离线软件导入入口，
由所选合法客户端缓存和正式 Fabric server 软件生成独立 backend-root 与 setup/mac-dependency-plan.json。
客户端源是含 versions、libraries、assets 的 Minecraft 安装目录；server 源是已经通过官方
Fabric Installer 完成安装并由自己阅读、接受 EULA 的目录，含 fabric-server-launch.jar、
server.jar 和 libraries。首次联网下载包装器不能作为完成的 server 安装。另选自己的
Fabric API 0.161.0+26.3 文件和 Java25 Contents/Home；工具只校验、复制这些本地软件。
缺少文件时先在自己的正常安装中补齐，再重试。导入没有网络下载或代理回退。
官方软件/资产通过正常合法安装取得，不将 vanilla Minecraft/账户复制进发布包。
保留自己的 MC world/playerdata/ledger；未准备它们时先按正常 Minecraft 安装流程准备。
玩家安装器使用 Python 3 标准库。原 MCP/标准保存 codec 另需在自己的同一 Python 环境准备
PalCraft-Dev/mcp/requirements-runtime.txt 中的 pyooz==0.0.8。若已合法取得对应本机 wheel，可离线安装：

```sh
python3 -m pip install --no-index --find-links '/自己的本地 Python wheel 目录' \
  -r '/自己的安装/PalCraft-Dev/mcp/requirements-runtime.txt'
```

Java/Minecraft 软件导入不会替代这项原 Python 运行依赖，也不会执行 pip。

复制本包根目录的 resume-parameters.example.json 到自己的 resume.json，将 null 换成
自己已经正常选择/观察的单机 world 目录、Pal UID、
Saved/SaveGames 数字目录和坐标原点。填写自己的 MC 名称；mc_uuid=null 时按该名称的原
OfflinePlayer 算法计算普通 UUID，不生成一个替代旧玩家的 UUID。已有 MC 玩家必须填写原名称/UUID。
新用户先通过正常单机菜单建立/选择自己的世界，不使用作者世界或本包造身份。
安装与实际授权分开：初始 profile 的 SID=null、enrollment_pending=true，不能授权输入。

先导入自己的合法软件到一个尚不存在的新目录，例如：

```sh
python3 launcher/install_standalone.py software \
  --backend-root '/自己的新目录/Mac Minecraft 软件根' \
  --minecraft-dir '/自己的正常 Minecraft 安装目录' \
  --server-dir '/自己的正式 Fabric server 安装' \
  --java-home '/自己的 JDK25/Contents/Home' \
  --fabric-api '/自己的 fabric-api-0.161.0+26.3.jar' \
  --resume-parameters '/自己的 resume.json' --dry-run
```

核对后去掉 --dry-run。该入口按本版官方 SHA1 检查当前客户端、87 个 Mac/Fabric 库、
server jar、asset index/objects 和 Fabric API，再生成原启动器实际读取的目录与计划。
如果正常 launcher 将 assets 缓存与 versions/libraries 分开保存，在同一命令显式加
`--assets-dir '/自己的独立 Minecraft assets 目录'`；该目录直接含 indexes 和 objects。
未指定时仍读取 `--minecraft-dir` 下的 assets。两种布局都只把正常软件复制到新 backend-root/assets，
独立资产源与新 backend-root 不能相互包含；不会创建源别名或复制账户、世界。
它保留你显式选定的 Java 路径，不要求搬入作者的 JDK。Fabric API 被放入 backend 根、
server 和该原 MC UUID 的 guest 三处正常 mods 目录；本包自身的 MC 模组随后由 backend 命令安装。
只有新目录会被创建。源目录只读；不复制 launcher_accounts、登录票据、registry、bottle、
world、playerdata 或原 server.properties。新软件根的 server.properties 使用本版原本机
127.0.0.1:25567 入口；你原正常 server 的 EULA 接受文件保持原字节。软件导入不会启动服务。
已有 MC world/playerdata/ledger 仍须按原正常 save/stop 和同一 UUID 的迁移流程准备。

安装到任意自己的独立目录，例如含中文和空格的目录：

```sh
python3 launcher/install_standalone.py install \
  --root '/你的目录/我的 PalCraft' --game '/自己的正版 Palworld' \
  --resume-parameters '/自己的 resume.json' \
  --bottle '自己的 Steam Bottle' --bottle-root '/自己的 Bottles/自己的 Steam Bottle' \
  --crossover-app '/自己的 CrossOver.app' --backend-root '/自己的新目录/Mac Minecraft 软件根' \
  --dry-run
```

核对后去掉 --dry-run。可选 --game-copy-mode apfs-clone 仅用于同一 APFS 卷。
默认 existing-selected 只读选定 bottle；create-owned 只创建 PalCraft-Player-* bottle，
它仍需正常官方 VC/Steam 安装和自己的合法账户登录，空 bottle 不等于 Steam-ready。
初始安装不启动游戏/后端，也不读写原 Steam、账户或 Saved。
实际游戏复制前还会只读校验上述软件、CrossOver 工具和显式所选既有 bottle；缺失时先停止复制并提示具体准备入口。
原工具生成的 .palcraft/standalone/scope.json 与 backend/MCP 配置均由所选 root、bottle、app、backend-root
推导，不含作者路径或实际 boot SID。模型/材质等随本包完整 base 安装，不要求复制作者安装目录。

将自己的完整私有 UserDir 通过原正常保存退出后的迁移流程搬入 PalCraft-Client-User，
或在此私有目录正常创建自己的世界。保留 Saved/LocalData/UserOption/备份；不改角色数据。
准备本包的同组 MC 模组到自己后端的三个正常模组位置（不会修改 world/playerdata）：

```sh
python3 launcher/install_standalone.py backend --root '/你的目录/我的 PalCraft' --dry-run
python3 launcher/install_standalone.py backend --root '/你的目录/我的 PalCraft'
python3 '/你的目录/我的 PalCraft/PalCraft-Dev/player-tools/launcher/palcraft.py' start \
  --root '/你的目录/我的 PalCraft' --boot-singleplayer
```

正常菜单加载自己的世界；standalone/normal-load-copied-SP-world.lua 也通过原 scope 取得自己的
world 与 Level 路径，不含作者的 4123/账户目录。原 queue_player_operation.py、
observe-owned-SP-integration-context.lua、publish_standalone_permission.py 完成真实当前
PID/FILETIME/code/loaded-world 观察；之后使用原 SessionEnrollment enroll/verify 与 registry，
将真正本轮凭据写到本安装 .palcraft/credentials/credential.json。不要复用前一次 SID/授权。
本包不新增登记协议或生成假 grant，观察/许可仍由原接口验证。

原正常登记得到公开 guest 清单后，准备本轮公开 profile（不会显示私钥）：

```sh
python3 launcher/install_standalone.py enrollment-profile --root '/你的目录/我的 PalCraft' \
  --guest-manifest '/本轮正常 guest.json' --output '/本轮公开 profile.json'
python3 '/你的目录/我的 PalCraft/PalCraft-Dev/player-tools/mac/scripts/prepare_launch.py' \
  --config '/你的目录/我的 PalCraft/PalCraft-Dev/player-tools/standalone/mac-runtime-config.json'
```

用原 start_role.py --launch ROLE.json --sync-receipt 正常同步回执启动 sharedMC/guest/HUD。
Java/HUD 同一 file-map、服务端实体 RPC/entities 与视觉 mirror bridge/entities 自动跟随新 root。
原 sync receipt 仍需正常 save/stop、相同 UUID 与 world/ledger 和当前实际登记事实。
原 747 promote --root ROOT --profile 本轮公开profile 附加 proxy/HUD，保同一 Host/Game 与 realm。
23 个 MCP 工具入口为 ROOT/PalCraft-Dev/mcp/server.py；AI/MC 各自配置由安装生成，原协议保持。

正常退出、维护与日志分卷
----------------------

Pal 正常 AutoSave/返回标题/Quit，MC 正常 save/stop，原 public stop 收尾本次 proxy/HUD。
如果本机独立安装要开启新的正常事件卷，必须先取得这一 root 的原正常 stop 维护回执。
使用原 producer/consumer 全停事实，不以日期或 GUI 消失代替。仅这个 event stream 分卷：

```sh
python3 launcher/install_standalone.py rotate-events --root '/你的目录/我的 PalCraft' \
  --normal-stop-receipt '/本 root 的正常维护回执.json' --dry-run
python3 launcher/install_standalone.py rotate-events --root '/你的目录/我的 PalCraft' \
  --normal-stop-receipt '/本 root 的正常维护回执.json'
```

旧 palcraft-events.ndjson 原字节移到 RPC/journal-archives/，保存 SHA/大小回执；active 原 path
由原 writer 下次正常 full snapshot 启动重新创建。没有 reader offset、copyrow、假 ACK 或 skip。
运行中的单机、MP 和其他玩家不能使用该入口；Saved、MCworld、food/escrow WAL、travel ACK 不动。
新进程重新正常 Load/观察/enroll/PV/R64，避免新 reader 从旧 1GB 生命周期历史卷重放。

监督器异常时使用原 status/recover-session 请求本 token 的正常退出，不按旧 PID 操作其他程序。
正常卸载使用下面命令：原 installer 默认保留整个私有 Saved；仅删除本包登记且未修改的后端模组，
自己的 backend world/playerdata/ledger 与修改过的文件保留，所选 bottle 保留。

```sh
python3 launcher/install_standalone.py uninstall --root '/你的目录/我的 PalCraft' --dry-run
python3 launcher/install_standalone.py uninstall --root '/你的目录/我的 PalCraft'
```

本批次正常更新与私有校验
----------------------

见 READY-BATCH-MAINTENANCE.zh-CN.txt 与 CANDIDATE-CHECKSUMS.json。
实际 MC 版本、SHA 和资源版本以 release.zip 内 manifest.json 的 minecraft_mod/mac_hud 字段为准，
保留原10.6目标文件名以维持原相对安装映射。本轮 MC 为10.10 target-snapshot-load 构件，SHA 为
17cc9cf3fa4514c088e076b0bce91105b7970a3aaaaa18e358690da07dee3be9。
原严格会话与已启用 sign receiver 的真实模块现纳入唯一 managed role；配置从当前 manifest 派生。
用此新外包的原 launcher/palcraft.py 执行普通 update，让同组生成器加载正确的 manifest 配置。

复现历史 10.6 JAR（D04）
------------------

```sh
python3 launcher/build_mc_10_6.py \
  --base-mod '/自己的 exact10.5-c35dbd.jar' --jdk-home '/自己的 JDK25/Contents/Home' \
  --runtime-root '/自己的 Mac Minecraft 软件根' --output '/新的输出/10.6.jar'
```

build/mc10_6 包含两份冻结 Java、相对 classpath 依赖与实际 zip 元数据 recipe。
真实本地 javac 只编译 HostState/HostLink，更新三项 class 与 version，保原 169 entry/168 class。
已用本入口一次实际重现完整 401a4ae60eb428d106aba448d42ba3a74b28eb7d06624184bc247228b58a89af；
没有游戏/网络/GUI，原 19 检查没有重跑。JDK25.0.4.1、exact10.5 base 与记录依赖为复现前提。
Build receipt 不是 HUD 像素或可玩性验收。

复现本轮完整 10.10 JAR（D04）
---------------------------

将本包 build/preview-json/source-bundle.zip 解压到自己的新源码目录。当前完整源码在
authenticated-target-load-provenance/source/mc；原实际 builder、recipe/helper/resources 在
authenticated-target-load-provenance/assembly-build。先在自己的解压副本中补齐 builder 的原相对 source 目录：

```sh
cd '/自己的新源码目录/authenticated-target-load-provenance/assembly-build'
cp -R ../source/mc ./source
python3 -B build_mc_10_10.py --input-source . \
  --jdk '/自己的 JDK25.0.4.1/Contents/Home' \
  --runtime '/自己的新目录/Mac Minecraft 软件根' \
  --fabric '/自己的 fabric-api-0.161.0+26.3.jar' \
  --websocket '/自己的 Java-WebSocket-1.6.0.jar' \
  --output '/自己的新输出目录/current10.10.jar'
```

source 目录尚不存在时只复制一次。builder 校验 recipe 中全部 103 个源/资源输入，实际编译其中
100 个 production Java，拒绝旧 mod JAR、项目 class 或预编译 profile。它按记录的 exact
JDK25.0.4.1、依赖 pin 与 ZIP 元数据构建；预期完整输出为上面 17cc9cf3… 的 557443 字节。
Java-WebSocket 是自己合法取得的普通第三方库，本包不下载它。编译失败或 hash 不同仍是失败，
保留自己的 .work 和 .build.json，不替换当前安装。软件导入只解决正常目录布局，不证明全套
构件已在另一台机器复现；完整 D04 与 GUI/游戏运行验收仍需实际证据。
