# MC 完整源码构建

这个入口从当前完整106个生产Java源生成新的MC bridge Jar。无需旧项目Jar或class；不下载、不安装、不启动游戏。author-source包含106个原生产源及4个原资源文件，未公开contractTest身份fixture、用户绑定、token或存档，正常产品身份接口代码保持。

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

work-dir和output必须是新路径，已有结果不会覆盖；不指定work-dir时使用新的临时目录。构建器核对全106源、资源和依赖hash，重新编译自有FabricCompileInterfaces helper，再从自供游戏Jar产生原两类编译接口，最后仅一次javac编译全部生产源。每个JVM单处理器、SerialGC，Unix下主动降低编译优先级。6个contractTest源不参与编译；测试矩阵不由这个入口执行。

运行Jar只来自本次新生成的178个dev/rehan项目class、4个作者资源、自供WebSocket完整Jar及许可文件；游戏/编译接口/helper class不入运行Jar。Manifest和ZIP顺序/时间自行生成，输出因此不承诺与历史290cb…整个Jar字节相同。依赖版本或源内容不符、编译失败、class数量不符会明确失败并保留本地work日志，不读取旧class补缺。修改作者源码时，应显式更新配方的源码hash并审阅变更。

成功后output旁的.build.json和work/build-receipt.json记录本次编译stage、PID、真实wait/exit及输出hash；失败后的编译日志仍留在work。这些是使用者运行入口后产生的本地结果，本目录没有预造成功receipt。

EXISTING-BUILD-EVIDENCE.json只引用此前真实私有完整106源构建：178个全新class，仅ClientInput与GuideProjection两class变化，另外176个与其原基线相同，三个编译进程真实wait0。该事实不等于这个新CLI已经执行。本轮CLI未运行、未重新编译，也未验证全新环境、完整玩家验收或D04全案通过。

2026-10-11：author-source 与 recipe 已同步本地完整 106 源构建的 WorldBridge 支撑列更新。该真实构建仅 WorldBridge.class 相对上一 10.12 JAR 变化，其余 177 类相等；这个便携 CLI 仍未执行，不能以已有专用构建代替新环境验收。

2026-10-11：author-source/recipe 再同步当前 ClientPalLife 残留死亡界面修补；原完整 106 源构建相对 10.13 仅该类变化，其余 177 类保持。本便携 CLI 仍未运行，专用构建不替代玩家流程验收。
