# Steam 音频初始化兼容入口

隔离 Mac 环境的 Steam 曾卡在 Wine CoreAudio 与 macOS 音频查询，随后主循环和跨线程 pipe 超时。一次官方启动仅对 Steam 临时禁用该驱动后，阻塞路径和原断言消失，Steam 继续运行；原 PalCraft 启动入口随后成功加载游戏 Mod。实际 MainWorld、Steam GUI 与离线许可仍未完成验收。

新增 `launcher/steam_compat.py` 是显式选择的独立辅助，路径从玩家配置取得。本次 Steam 声音和语音不可用，独立 PalCraft 游戏保持正常声音设置。默认启动入口不变，辅助不更改全局环境、bottle 配置或网络，也不会结束已有 Steam。

安装后用法与已验证 CrossOver 26.3 的版本范围见 [玩家说明](source/launcher/Steam-Compatibility.zh-CN.txt)。源码与对应原工具依赖在 `source`、`baseline` 中，字节 pins 见 `SOURCE.json`。

`python3 validate-entry.py` 可复现误选配置与不支持版本在创建进程前拒绝，以及真实无害 Python 子进程返回码 23 的保留。它不运行 Wine、Steam 或游戏，生成的 `fixture` 和 `VALIDATION.json` 留在本地。主负责人另用真实安装做只读计划，实际配置和父进程环境保持不变；这些验证没有签发游戏就绪或完整42项通过。
