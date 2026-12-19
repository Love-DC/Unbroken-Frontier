# Windows 首次寻食节奏：短时对照

默认新档种子 20261130，居民饱食从 100 开始，降到 25 才进入寻食。每个世界小时消耗 12.5；工作、走路、环境和普通事件不会另扣饱食。暂停不推进，3× 只把同一模拟时钟乘三。到阈值不是吃到食物，找路、采集、厨房、搬运、等待与玩家暂停都另算。

| 测量条件 | 1× 首次寻食预测 | 3× 首次寻食预测 |
|---|---:|---:|
| 原默认，耗粮 12.5 / 世界小时 | 6 小时 | 2 小时 |
| 隔离对照，只把耗粮乘 8 | 45 分钟 | 15 分钟 |

用 `godot/scripts/dev/test_hunger_pacing_window.gd` 从正式菜单新建隔离 Windows 游戏。四个参数为 `default-1x`、`default-3x`、`contrast-1x`、`contrast-3x`（放在 Godot 的 `--` 之后）。需原生 900×600、全新独立 APPDATA、名称以 `uf-hunger-pacing-` 开头，并使 `UF_CI_ISOLATED_PROFILE` 指向此目录。每组在正常 1× 或真实点 3× 之后测 8 秒墙钟与世界时钟，同时记录开局库存。对照只加速饱食消耗，不加速世界，也没有在 8 秒内验证首次进食。参数不写入存档、切换世界时重置，不是玩家设置或新的默认难度。

[Ludeon 对 RimWorld 场景系统的说明](https://ludeon.com/blog/2016/05/steam-release-this-summer-with-scenario-system/) 与 [Bay 12 对初期食物与种植衔接的开发记录](https://www.bay12games.com/dwarves/dev_2010.html) 可作方法参考：把开局储备和持续规则分开调，不复制别的游戏的旧计时数值。
