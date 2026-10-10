# 第三方来源与许可

作者源码与构建 helper 延续本目录 LICENSE 中的 MIT 版权声明，包括 Rehan、universal-modder contributors 与 adkeb。这个许可文件不授予第三方游戏或依赖的权利。

本源码目录不包含 Minecraft、JDK、Fabric、ASM、WebSocket 或其他缓存二进制。所有依赖由使用者从自己的合法缓存提供；build_recipe.json 记录固定版本、相对 Maven 路径与 SHA256，不执行下载或搜索本机配置。

| 输入 | 来源与保留方式 |
| --- | --- |
| Minecraft 26.3 和 libraries | 使用自己的官方 Minecraft 安装/启动器缓存。游戏 JAR 只参与编译，不能进入作者运行 JAR。相关游戏及 Mojang 依赖许可随原缓存保留。 |
| JDK | 使用自己的合法 JDK；已有实际构建版本为25.0.4.1，目标为Java25。许可随原JDK发行版保留。 |
| Fabric Loader/API 与依赖 | 使用 [Fabric Maven](https://maven.fabricmc.net/) 的已有缓存；固定API发行包为0.161.0+26.3。只抽取声明的嵌套Jar到本地编译工作目录，保留原包及其许可元数据。 |
| ASM 9.10.1 | 使用原libraries缓存的org.ow2.asm工件。只供自有helper构造编译接口使用，不加入作者运行Jar；其许可随原工件保留。 |
| Java-WebSocket 1.6.0 | 原缓存Jar内Maven POM声明MIT，指向 [上游LICENSE](https://github.com/TooTallNate/Java-WebSocket/blob/master/LICENSE)。使用者还须提供原完整LICENSE文件。构建器嵌入完整原Jar并另外保存该LICENSE，不删去Jar内原Maven/版权元数据。 |

编译期两份net/minecraft接口class来自使用者自己的游戏Jar，并只留在新建work目录；输出Jar明确禁止这些class与helper class。输出保留作者MIT许可、原WebSocket完整许可及本说明。
