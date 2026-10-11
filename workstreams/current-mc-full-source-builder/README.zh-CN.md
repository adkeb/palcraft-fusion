# MC 完整源码构建

这个入口从当前完整109个生产Java源生成新的MC bridge Jar。无需旧项目Jar或class；不下载、不安装、不启动游戏。author-source包含109个生产源及4个原资源文件，未公开contractTest身份fixture、用户绑定、token或存档，正常产品身份接口代码保持。

准备Python3.9+和支持Java25的自供JDK。已有真实构建使用JDK25.0.4.1、Minecraft26.3、Fabric API0.161.0+26.3及Java-WebSocket1.6.0。build_recipe.json固定133项classpath的相对路径和SHA256；libraries目录直接包含org/、com/、net/等Maven缓存目录，具体缓存内容须与配方一致。配方保留原已用过的Mac缓存profile，不能据此承诺任意其他平台或全新安装环境都已通过。

示例路径全部是你自行准备的本地目录；可替换为自己的合法缓存，含空格的路径需加引号：

```sh
python3 build_mc.py \
  --source ./author-source \
  --jdk ./inputs/jdk \
  --minecraft ./inputs/26.3.jar \
  --libraries ./inputs/libraries \
  --fabric-api ./inputs/fabric-api-0.161.0+26.3.jar \
  --websocket ./inputs/Java-WebSocket-1.6.0.jar \
  --websocket-license ./inputs/Java-WebSocket-LICENSE \
  --output ./dist/palcraft-mc.jar \
  --work-dir ./build/fresh-mc
```

work-dir和output必须是新路径，已有结果不会覆盖；不指定work-dir时使用新的临时目录。构建器核对全109源、资源和依赖hash，重新编译自有FabricCompileInterfaces helper，再从自供游戏Jar产生原两类编译接口，最后仅一次javac编译全部生产源。每个JVM单处理器、SerialGC，Unix下主动降低编译优先级。6个contractTest源不参与编译；测试矩阵不由这个入口执行。

运行Jar只来自本次新生成的197个dev/rehan项目class、4个作者资源、自供WebSocket完整Jar及许可文件；游戏/编译接口/helper class不入运行Jar。Manifest和ZIP顺序/时间自行生成，输出因此不承诺与历史290cb…整个Jar字节相同。依赖版本或源内容不符、编译失败、class数量不符会明确失败并保留本地work日志，不读取旧class补缺。修改作者源码时，应显式更新配方的源码hash并审阅变更。

成功后output旁的.build.json和work/build-receipt.json记录本次编译stage、PID、真实wait/exit及输出hash；失败后的编译日志仍留在work。这些是使用者运行入口后产生的本地结果，本目录没有预造成功receipt。

EXISTING-BUILD-EVIDENCE.json引用当前真实私有完整106源构建：191个全新class，原180类中仅WorldBridge.class变化、另新增11类，三次编译进程实际wait0；旧93和103证据保留。本便携CLI本轮未运行，专用构建不等于新CLI、全新环境、完整玩家验收或D04全案通过。

2026-10-11：author-source 与 recipe 已同步本地完整 106 源构建的 WorldBridge 支撑列更新。该真实构建仅 WorldBridge.class 相对上一 10.12 JAR 变化，其余 177 类相等；这个便携 CLI 仍未执行，不能以已有专用构建代替新环境验收。

2026-10-11：author-source/recipe 再同步当前 ClientPalLife 残留死亡界面修补；原完整 106 源构建相对 10.13 仅该类变化，其余 177 类保持。本便携 CLI 仍未运行，专用构建不替代玩家流程验收。

2026-10-11：author-source/recipe 已同步已审核104v3的持久地面登记、有界调度和脚下／头部优先处理；专用完整106源编译实际退出0，191个全新class，仅WorldBridge.class改变、11个nested新增，其余原class与资源字节相同。本便携CLI仍未执行，实机资源出入仍未通过。旧93/103构建证据分别保留。

2026-10-11：完整源码与配方已同步10.17，包含正常材料兑换按钮及地面支撑列的空值修复。专用生产编译一次生成191个class并退出0，未复用旧项目class；实机功能随整包继续验收。

当前配方与完整源码已同步10.18：109个生产源、197个实际class，新增战斗附加效果桥接。专用全量编译退出0；实机伤害、生成与资源主流程继续整合。

2026-10-11：完整 author-source/recipe 已同步原 Shift 潜行与 secondary-use 配对输入。专用构建从 109 个生产源新生成 197 个项目 class，三个 JVM 实际退出 0，只有 ClientInput、HostState 与其 Pose class 变化；本便携 CLI 仍未执行，实机潜行放置尚未验收。最新专用构建范围见 LATEST-BUILD-EVIDENCE.json。

2026-10-11：完整 author-source/recipe 已同步真实菜单交互、潜行放置和实际工具／挖掘进度指导。专用完整 109 源构建生成 197 类，三 JVM 实际退出 0，仅 PlayFeedback、PlacementGuide 两类变化。本便携 CLI 仍未执行，界面实机验收未完成。

2026-10-11：完整 author-source/recipe 已同步实际严格会话角色的兑换入口。专用完整 109 源构建生成 197 类，三 JVM 实际退出 0，只变更 ResourceExchange 及其两 nested 类。本便携 CLI 仍未执行，旧退款与新交易实机验收未完成。

2026-10-11：完整 author-source/recipe 已同步当前角色兑换和真实冷启动回退源的三 Java 配对改动。专用完整109源构建生成197类，三JVM实际退出0。本便携CLI仍未执行，完整冷启动、回退与兑换尚待实际验收。
