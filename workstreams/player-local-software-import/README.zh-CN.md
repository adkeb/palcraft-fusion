# 普通玩家的本地软件导入

新增普通命令，从玩家显式选择的合法 Minecraft、Fabric Server、Java 和 Fabric API 安装中离线导入软件。独立 assets 缓存也可以显式选择。导入按本版依赖校验，生成原启动器实际读取的计划和目录，不复制账号、世界或登录票据。

同时补齐原文档引用但未打包的空 resume 模板，并在复制游戏前检查软件、CrossOver 和所选 bottle。Java 使用玩家明确选择的路径。完整命令、准备要求及当前源码构建布局见 [玩家指南](source/PLAYER-INSTALL.zh-CN.md)。

一次真实导入已成功：5251 个软件文件、695167435 字节；原配置生成器返回 0，88 个 classpath 文件以及 Fabric API 三处目录均存在。官方文件校验没有替换，也没有用模拟文件。该流程未启动游戏、JVM、后端或端口，未安装当前项目的 MC 模组。脱敏证据见 [ACTUAL-SOFTWARE-SUMMARY.json](ACTUAL-SOFTWARE-SUMMARY.json)。

候选 45 已包含源码、模板与指南并通过包审；普通玩家的完整安装、登记、游戏启动和玩法验收仍未完成，D01、D02、D04 和原 42 项继续保留。
