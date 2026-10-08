# 卸载时恢复安装前的原文件

原候选 41 的安装事务会备份覆盖前的文件，但卸载只删除仍与安装记录一致的文件，没有恢复原备份。原设置可能因此丢失。安装前文件恰好与新文件同 SHA 时，旧实现还会跳过备份并取得文件所有权，随后误删它。

修复会记录第一次接管的原文件和备份，普通更新保留这份记录；卸载先核对原备份，再恢复原文件。旧安装从原已提交事务读取首次接管记录。安装器自己复制的游戏文件不算用户原文件，用户修改过的文件继续保留；存档和外部 bottle 不参与删除。

`source-baseline` 是原候选 41，`source-patch` 是第一版修复，`source-v2` 补齐同 SHA 与自有复制文件的区别。`installer-core-v2.patch` 是原 41 到最终修复的差分。文件 pins 见 `SOURCE.json`。

已用真实 `_apply`、`uninstall` 实现验证四个隔离场景：旧安装连续更新后恢复首次原设置；更新移除目标后仍恢复原文件；原备份损坏时在删除前停止；同 SHA 原设置保留且自有复制文件移除。模拟存档与外部 bottle 哨兵均保持原内容。这些是合成文件测试，完整 D03 玩家安装卸载仍未验收。

可在此目录复现；每个 `--name` 使用一个新名称：

```sh
python3 run-fixture.py --source source-patch --writer-source source-baseline --name legacy-check --two-transactions
python3 run-fixture.py --source source-patch --name retired-check --retire-settings
python3 run-fixture.py --source source-patch --writer-source source-baseline --name damaged-check --damage-backup
python3 run-same-sha-fixture.py
```

脚本只创建自己目录中的模拟文件，生成的回执包含本机测试路径，应保留本地。没有复制真实游戏、存档、账号或 bottle。
