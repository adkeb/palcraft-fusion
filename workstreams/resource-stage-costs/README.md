冻结 80 的资源 reader 聚合计时候选，只修改两个现有 Lua payload。默认关闭；本轮仅按 Root 授权对两个 Lua 各执行一次 luac-p，回执见 validation/parse-exit-receipts.json。没有 fixture、replay、compile 或运行游戏，当前 live 80 未变。

开关：`PALCRAFT_RESOURCE_TIMING=aggregate`，在客户端模块正常加载时读取一次。关闭时不调用计时用的 `os.clock`，原 status 不增加诊断字段。开启时，仅在原 `palcraft-collision-status.json` 的 `resource_timing.buckets` 输出每桶 `count / sum_ms / max_ms`；固定 11 个桶，不记录逐 op、行内容、堆栈或新日志。数据从该 companion 模块正常加载起累计；后续同一 TX 的 90 秒观察应保留启动前基线，与实际 session/seq/offset 一起解释，不能将全部累计数视为该 TX 独有耗时。

| 桶 | 实际计时边界 |
|---|---|
| `reader_io` | 原 io.open → seek/read(262144)/pending 追加/offset/close，每批一次；包括文件不存在的 read attempt |
| `row_decode` | 原每条非空完整行的 J.decode，仅 decode；不对 row.ops 计时 |
| `world_ingest` | 原 M.world:ingest(row)，含该调用原有回调 |
| `companion_views_ingest` | 原 M.chunk_consumer.on_row，含原 transform、late seed、Views/Scheduler ingest |
| `reader_batch` | 上述 read 到整批 while 消费结束，含分行、view-cache、observe 和其他原 row 分发 |
| `chunk_tick` | 原 M.chunk_consumer.tick，含 bootstrap、Views/Scheduler/native step 与 bounded retirement |
| `material_tick` | 原 native_visual_pipeline 中所有 material instance:tick 的一轮循环与原 assert；不含 animation/capture/sign |
| `visual_tick` | 原视觉 tick 的外层，含 GameplayStatics 时间读取及 animation/material/capture/sign |
| `tick_body` | 原 tick 的 pcall 主体前后，含 realm/context、reader、items/legacy、chunk/visual/observer；不含后续 status/write/end_frame/schedule |
| `status` | 原 M.status 构造所有原字段及子 status 调用；不含聚合字段的固定小表复制、JSON encode 与文件 write |
| `status_write` | 原 realm 分支的完整 pcall(write(...,M.status()))，含 status、聚合快照复制、JSON encode、文件 write；无 realm 分支包围原直接 write，不增加 pcall |

使用同一 Lua/CRT `os.clock` 的毫秒差值，不跨进程相减。包含关系是 `reader_batch` 包含 read/decode/ingest，`visual_tick` 包含 material，`tick_body` 包含前两者和 chunk，`status_write` 包含 status，因此不能把所有桶相加。chunk 细分直接复用原 `chunk_consumer.views.stats.step_timing.regions`，不再对几何 op 或原生调用增加计时。只有返回的边界计入该桶，计时 count 不代表处理成功；原错误路径保持。status_write 在原 write 返回后结算，其样本会在下一次原 status 输出中出现，不重写已写文件；不含 realm:end_frame 和后续 schedule。

material 的实际 factory 链：冻结 80 `base/palcraft-collisions.lua:409` 原样调用 `dofile(dir..'native_visual_pipeline.lua').new({models=models,json=J,bridge_root=SHARED,origin=O,context=context,companion=M})`。候选该原调用为 `source/palcraft-collisions.lua:434`，未改变传参。`M.resource_timing` 仅在开关开启时设于同一个 M；factory 内通过已有 `o.companion` 取得该对象，计时原 instances material tick 循环，没有另注册 handler 或造 companion。

正常启用路径（仅下次 Root 审批后正常整包更新与启动；下面配方本轮未执行）：既有 `launcher.runtime.crossover_environment` 拷贝正常启动环境；`crossover_menu_helper.native_environment` 保留 `CX_ENV` 中非专用字段，然后执行原 vendor app。用正常 launcher 的进程环境追加本键即可，不编辑 live 文件、profile、ready、身份或 ACK，也不重建网络连接。

```sh
python3 -B - /path/PalCraft-Player/launcher/palcraft.py /path/PalCraft <<'PY'
import os, shlex, sys
env = os.environ.copy()
fields = shlex.split(env.get('CX_ENV', ''))
fields = [field for field in fields if not field.startswith('PALCRAFT_RESOURCE_TIMING=')]
fields.append('PALCRAFT_RESOURCE_TIMING=aggregate')
env['CX_ENV'] = shlex.join(fields)
argv = [sys.executable, '-B', sys.argv[1], 'start', '--root', sys.argv[2], '--boot-singleplayer']
os.execve(sys.executable, argv, env)
PY
```

这保留原 CX_ENV assignments 与既有正常启动参数；继续沿当前 trace 关闭的环境启动。不传本键即默认关闭；若父环境已经含本键，移除该 assignment 后再正常启动即关闭。该开关不改变 reader 的 262144 字节 cap、50 ms 调度、原处理顺序/验证/结果/错误、场景范围、deadline、ready 或 ACK。计时本身存在固定采样与 status 小表开销，本候选不是吞吐修复，也不代表资源主流程通过。

`base/` 为 frozen80 release 的两个原始源文件；`source/` 为候选；`source.patch` 是精确 diff。palcraft-collisions 已在 69 项 cumulative spec；native_visual_pipeline 是现有 payload，但尚未在该 cumulative spec，下一次采纳时需正常新增该源码 slot（69→70），不得增加 player payload。
