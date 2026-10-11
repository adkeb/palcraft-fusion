# 当前角色的材料兑换与旧保留交易恢复

正常材料兑换和余额查询读取当前严格认证的 BridgeSessions 身份。Standalone 使用现有 Feature resolver 获取实际本地 authority，不要求联机 NetConnection，继续核对原世界和当前 authority 会话。

旧请求的角色 UID 和指纹保持原样。只有精确的既有正常迁移记录，以及原耐久 WAL 确认 Pal 尚未开始 claim、lease 或 effect，才返回原协议的 rejected，由原 MC 保存标记退款流程恢复保留材料。任何已经开始或不确定的交易继续保留原记录。

保存证明使用真实收据中的 player_data 路径，限定同一个 MC 世界中的 players/data 或旧 playerdata 及相同 UUID；保留原 NBT 保存标记、竞态与交易检查，不新增解析器或信用。

六份配对源码已审阅，Lua 和 Python 各完成一次语法检查。完整 Java 编译与实际旧交易退款、新材料兑换仍待验证。
