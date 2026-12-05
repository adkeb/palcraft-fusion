# PalCraft Fusion
> **English Overview**  
> **PalCraft Fusion** is an experimental *Palworld × Minecraft* cross-engine bridge and AI tooling suite featuring AI-driven base building/management, live storage sync, native Unreal/rendering hooks, and MCP tool adapters (`palcraft/mcp`, `palcraft/mc`, `palcraft/native`, `palworld-live`).  
> *Note: Active experimental development; this repository publishes source code, build/asset generators, and portable tooling only (no proprietary game assets).*

---

《幻兽帕鲁》× Minecraft 联动，以及供 AI 使用的基地建造、管理、仓储和 MCP 工具。

公开作者源码、原生桥接、构建与资产生成工具、安装器和实验组件。**项目仍在开发，尚未完成完整可玩验收。**

## 当前状态

2026-10-12，开发环境为 macOS、CrossOver、Steam 离线单机与本地 Minecraft 后端。候选 164 已正常更新并保留原存档，继续主要玩法。工作台放置和打开、原付费箱子的施工／保存／登记已有实际结果；155、160 正常保存、返回标题和退出均已完成。**完整玩家体验尚未完成验收。**

164 合入真实玩家生命／食品在后台场景更新期间继续同步，以及完整 END 只处理受影响列和区块的消费修复。保留完整世界范围、正常物品消耗与原提交／ACK；实际进食、实体战斗和资源往返继续测试。完整 MC 从 109 个生产 Java 源生成 197 类，未因本轮 Lua 修改重复编译。源码和构建配方提交本地，未上传 GitHub。

查看 [当前状态和验收范围](docs/STATUS.md)、[构建说明](docs/BUILD.md) 和 [Standalone 安装源码说明](player-standalone/README.zh-CN.md)。[实验发布包](https://github.com/adkeb/palcraft-fusion/releases) 属于较早公开组件，最新本地开发成果未上传。

## 源码地图

| 目录 | 内容 |
| --- | --- |
| `palcraft/client`、`palcraft/server` | Lua 客户端与权威侧组合、模型、碰撞、物品、实体、流体、维度与角色控制 |
| `palcraft/mc` | Minecraft/Fabric Java 联动基础；后续增量见 `workstreams` |
| `palcraft/native`、`palcraft/render` | Unreal 网格、碰撞、输入、相机、材质、共享帧和原生桥接 |
| `palcraft/mcp` | AI 基地与仓储工具、MC 控制工具及本地队列适配器 |
| `palcraft/installer`、`palcraft/launcher`、`player-standalone` | 安装、启动、会话、恢复、构建与卸载实现 |
| `mac` | macOS HUD、帧传输和本地后端脚本 |
| `palworld-live`、`palworld` | AI 生存建造、基地管理、材料消费、箱子合并分类 |
| `modules`、`workstreams`、`experimental` | 各项源码增量、构建配方与限定验证范围 |
| `palcraft/tests` 及模块内 `tests` | 现有针对性测试与验证工具 |
| `tools/legacy` | 历史作者工具；当前启动入口见安装说明 |

最新控制增量包括 [RAW 输入与物理捕获分离](workstreams/native-raw-host-capture)、[普通鼠标与回中基准](workstreams/mac-ordinary-motion-warp-centre) 和 [客户区屏幕中心修正](workstreams/mac-client-screen-centre)。生命周期增量包括 [权威快照晚接入补齐](workstreams/late-authoritative-snapshot-native-catchup)、[正常已保存世界关闭](workstreams/normal-saved-world-shutdown)、[TCP 端口复用检测](workstreams/reusable-tcp-port-probe) 和 [在线性能设置](workstreams/live-owned-power-profile)。各项保留源码检查与实机结果的范围；当前转向尚未验收。 [真实鼠标事件消费与回中序号修正](workstreams/consumed-wm-cursor-warp) 已完成首轮实机，定位后续 [初次捕获与合并位移修正](workstreams/host-initial-coalesced-motion)，该修复已安装。 [回中消息顺序与输入来源记录](workstreams/queued-centre-action-observation) 已完成编译和实机首轮，位移丢失仍待修复。 [复活落点的当前坐标修正](workstreams/native-home-current-spawn) 已完成源码检查，实机复活尚未验收。 [已保存场景的缺失锚点清理](workstreams/saved-home-shutdown-anchor) 已随落点修正安装，正常退出已有实机结果，复活后的场景衔接仍失败。

## 使用与资源

需要自行提供合法安装的游戏、CrossOver、Java 和 Fabric 依赖。模型与纹理由本仓库的提取、转换和生成工具在自己的本机生成。

公共配置使用占位参数；世界、玩家和授权由自己的正常加载、观察与登记流程取得。基地建造遵守正常生存的科技与材料成本，仓储沿原物品系统执行。

个人存档、账号凭据、私钥、运行队列、交易日志和个人测试快照未公开。商用游戏文件及提取的纹理、模型不随仓库发布。

## 许可

作者扩展沿用 [MIT](LICENSE)，第三方代码与接口保留原许可和 [说明](THIRD_PARTY.md)。Minecraft、Palworld、CrossOver 与 Unreal 的商用文件不在本仓库许可授予范围内。

历史候选与排查结果见 [开发记录](docs/history/2026-10-07-development-record.md)。
