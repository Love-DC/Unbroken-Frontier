# Unbroken Frontier — Godot 工程

这是 Unbroken Frontier 的 Godot 4.7 工程根目录。默认启动场景是
`res://scenes/game/colony_world.tscn`：直接进入当前可运行的殖民地原型世界
（区块流送、殖民者、摄像机、战争迷雾、地表资源与植物生态层、存档/读档）。
尚无正式主菜单或美术资产；这是原型阶段的正式入口，不是测试场景。

## 启动

- Godot 4.7.2 打开 `godot/project.godot`，运行主场景即殖民地原型。
- 命令行：`Godot_v4.7.2-stable_win64_console.exe --path godot`
- 存档默认槽 `default`，正式入口在存档存在时自动读取；没有存档时从确定性基线开新世界。
- 基础操作：左键选中殖民者，右键下达移动/采矿指令；`B` 放置研究台，`X` 拆除，`R` 研究，
  数字 `0..4`（Shift+数字为研究优先级）设置工作优先级。

正式入口复用原有运行时脚本，不挂任何测试 Driver：

- `scripts/dev/colony_exploration.gd`：世界控制器、时钟、迷雾、存档与输入；
- `scripts/world/`：区块、生成、流送、视图、资源/植物生态与存档；
- `scripts/dev/exploration_hud.gd`：当前原型 HUD（正式入口默认可见）。

## 自动化验证场景

这些场景保留在 `scenes/dev/`，可独立运行，不参与默认启动：

| 场景 | 用途 |
|---|---|
| `plant_ecology_test.tscn` | 植物生态：full / legacy / broken / shot 四模式 |
| `colony_exploration_test.tscn` | MVP-01 殖民地 + 迷雾 + HUD |
| `persistence_test.tscn` | MVP-02A 存档与槽位隔离 |
| `ore_loop_test.tscn` | MVP-02B 地表矿循环 |
| `building_research_test.tscn` | MVP-02C-A 建筑与研究 |
| `autonomous_work_test.tscn` | SDD-01 自主工作 |
| 其他 `*_test.tscn` | 导航、时钟、流送、TileMap 预算等回归 |

每个 Driver 通过 `--` 后的 `--uf-*` 参数选择模式；命令、日志与技术证据在
[`../docs/technical/evidence/`](../docs/technical/evidence/)。
Issue #21 的完整运行记录见 [`../docs/technical/evidence/issue-21/RUN_HEAD.md`](../docs/technical/evidence/issue-21/RUN_HEAD.md)。

## 项目文档

设计、规格、SDD 与审查记录都在仓库根目录的 [`../docs/`](../docs/)：

- [`../docs/game-design/`](../docs/game-design/)：已确认的设计基线；
- [`../docs/production/`](../docs/production/)：SDD 索引、规格与差距矩阵；
- [`../docs/technical/`](../docs/technical/)：各 Issue 的技术说明与实测证据。

`docs/` 留在仓库根目录，不属于 Godot 工程；不要把工程与文档混在一起扁平化。
