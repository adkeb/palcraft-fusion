独立的 metadata-only inspector，使用现有 UE4SS DLL 的真实导出读取 UFunction/FProperty 尺寸、偏移、对齐与flags；不解析或调用ProcessEvent，不分配参数帧，也不调用Setup/Spawn。Lua侧由当前真实GameThread/realm/epoch及固定UObject/UFunction目录提供实际句柄，结果只是布局观察。

源码已审阅；唯一离线Zig构建实际退出0，6条getter指针转换warning保留，PE唯一新export为inspector。一次真实游戏 POD 观察已完成：Actor 位置方法的参数大小24字节、返回值24字节且对齐8。这个方法的 getter 结果已获得；其它大函数及实际调用仍未验收；不是NPC或战斗修复，不能绕过当前512帧限制。

本模块尚未注册进当前112。CPP只依赖本机Windows headers、kernel32/advapi32/CRT，不需Epic私有头。构建示例须自行提供合法Zig及Windows缓存；相关源/产物指纹见BUILD-EVIDENCE.json，当前UE4SS限定0bb2b3fc6664257bf264ab5d21311d2c333407720652e5c335aac6e0e888f5e4。


113 的临时一次观察入口和实体 owner 导出补丁已保存在 `source/integration/`。入口使用既有 Standalone realm、进程权限和 GameThread 队列，从实际安装路径定位配对源码。当前112只能观察真实玩家的 POD 方法；两个大参数函数在已有 owner 没有导出句柄时保持待完成。导出补丁仅返回同一个实体实例闭包已有的 manager/database，尚未应用到当前游戏。

一次 POD 布局观察已实际成功保存。临时入口的外层序列化因不同 JSON 实例的数组 metatable 失败，原失败保留，后续入口改为返回编码字符串。这里保留的是源码，不包含游戏存档、身份凭据或观察成功声明。后续动态参数帧与非POD复制/销毁仍需实现，当前没有目标函数调用许可。


后续115适配使用当前已注册实体实例的原闭包验证 manager/database 来源；数据库无需被假定为 world 成员。真实 class/function/property 归属检查保留。入口返回编码 JSON 字符串，修复临时源码与主模块各自 JSON 数组 metatable 的序列化冲突。新适配已合入候选115的源码交付，尚未取得两个大函数的实机布局；该补丁替代旧导出方案，不叠加。
