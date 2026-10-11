场景准备使用 chunk builder 当前已验证的真实 block 与 dimension，避免在 World END 发布前只查询旧 canonical world 而误判模型不可用。原 World END、native commit 与 epoch/fence 提交门保留；真实 tint scope 不匹配时暂存已有场景的重建键，对应实际绑定／回复后再重建。没有允许未知 fallback、造方块、删掉树叶或缩小资源世界。

chunk_geometry 前像必须为已审核105v2，material_live_wiring 前像为103；两文件必须配对使用。原23个橡树叶块的模型本身均能生成6面，旧packet的详细why已退休，源码机制是当前最符合数据的定位。新两源语法解析退出0；实际资源进入、材质、采掘和回程仍等待新整包主流程。
