动态参数帧和实际实体创建接入。新桥按游戏反射所得大小、偏移与对齐分配参数；由真实属性 InitializeValue、CopyCompleteValue 和 DestroyValue 处理非POD数据。Setup 输出保留为同一次调用范围的不透明值，输入到 Spawn，随后回到原移动、伤害、死亡和掉落路径。旧 SDK 的固定512字节包装不用于这两个方法。

正常启动可由原实体 owner 自动取得两个函数的真实布局，缓存当前进程与世界；已有同epoch报告可复用。没有新的周期任务或任意地址调用接口。原实例和 GameThread 持有调用，结果不确定时保留请求并避免重复创建。

源码已审，唯一缓存离线编译退出0。实机只完成布局观察：Setup913字节、Spawn1024字节，两者保存结构均880字节；新动态调用、真实实体和完整战斗尚未验证。未把源码或编译成功视作玩法通过。候选119正合并这些运行模块，存档保留、普通生存规则不变。

源码构建使用source/native/dynamic_parameter_frame.cpp、同目录headers，以合法已安装Zig执行 x86_64-windows-gnu、C++17、-O2、-shared 并链接 kernel32/advapi32。配套独立反射观察器来源见 ../reflection-metadata-inspector。原UE4SS限定SHA0bb2b3fc6664257bf264ab5d21311d2c333407720652e5c335aac6e0e888f5e4。

Candidate119 normal package is complete; source/build success is not gameplay acceptance.
