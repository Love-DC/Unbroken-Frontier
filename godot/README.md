# Unbroken Frontier — Godot 工程

这是 Unbroken Frontier 的 Godot 4.7 工程根目录。默认启动场景为项目自己的
主菜单 `res://scenes/menus/main_menu/main_menu.tscn`。菜单中的 **Enter Colony**
进入 `res://scenes/game/colony_world.tscn`，该场景复用当前殖民地运行时，
不挂任何自动化测试 Driver。

## 启动与基础界面

- Godot 4.7.2 打开 `godot/project.godot`，运行项目即可进入主菜单。
- 命令行：`Godot_v4.7.2-stable_win64_console.exe --path godot`
- 主菜单保留 Enter Colony、Options、Credits、Exit。
- 进入殖民地后按 `Esc` 打开暂停菜单；可继续、重启当前场景、打开设置、返回主菜单或退出。
- Options 复用模板的 Controls、Inputs、Audio、Video 和 Game 选项页。
- 场景切换复用 Maaack Scene Loader 与 loading screen；音乐和 UI 声音控制器通过 Autoload 提供。
- 存档默认槽为 `default`。殖民地入口检测到该槽已有存档时会自动读取；没有存档时从确定性基线启动。
- **当前没有独立的新建世界/存档槽选择界面**；Enter Colony 进入默认槽，不声称提供存档管理功能。

## 殖民地原型操作

- 左键选中殖民者，右键下达移动/采矿指令。
- `B` 放置研究台，`X` 拆除，`R` 研究。
- 数字 `0..4` 设置采矿优先级，Shift+数字设置研究优先级。

正式殖民地入口复用现有运行时脚本：

- `scripts/dev/colony_exploration.gd`：世界控制器、时钟、迷雾、存档与输入；
- `scripts/world/`：区块、生成、流送、视图、资源/植物生态与存档；
- `scripts/dev/exploration_hud.gd`：当前原型 HUD（正式入口默认可见）。

### 暂停殖民地自动补种

打开「殖民者 / 工作」面板，在种植区按钮下选择「全殖民地：暂停自动补种」。只暂停自动取种和补种，区域标记不删除；成熟作物、手动播种和应急采果不受影响。已经取到手上的浆果不会消失，仍可像普通食物一样处理。

暂停状态随当前殖民地存档保留；旧档默认自动补种。旧版游戏不识别此设置，读取新档时按自动补种开启处理；若再保存，将丢掉暂停状态。降级前请先备份。

### 地下工业设备供电

右键已建成的探地扫描仪或深钻机，选择「关闭设备供电」或「恢复设备供电」。停供只移除该设备的负载，不拆设备、不切断现有线路；检查面板会明确显示手动关闭。原有操作在停供时不推进，恢复供电后按原规则继续。

旧存档里的设备默认开启。新版本会保存手动关闭状态，旧版游戏不识别这个开关，读新存档时会把设备按开启处理；若回退版本，先保留原档副本，不要依赖停供状态。

## 保留的模板与插件

工程保留了原有模板提供的通用框架和第三方插件代码，包括主菜单/弹窗框架、
设置页、暂停菜单、场景加载、音乐和 UI 音效控制器，以及 Beehave、
Dialogue Manager、Phantom Camera、GLoot、Plugin Updater、Clean Copy Examples
和 VortarisECS。原来启用的编辑器插件保持启用；GLoot 与 Clean Copy Examples
代码保留，但不作为当前默认启用插件。

这些能力是否已经接入具体玩法，应以实际调用和后续实现为准；“当前暂未调用”
不构成删除插件源码的理由。每个插件自己的许可和归因文件保留在
`addons/<plugin>/`。

## 自动化验证场景

以下场景保留在 `scenes/dev/`，可独立运行，不参与默认启动：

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
Issue #21 的完整运行记录见
[`../docs/technical/evidence/issue-21/RUN_HEAD.md`](../docs/technical/evidence/issue-21/RUN_HEAD.md)。

## 项目文档

设计、规格、SDD 与审查记录都在仓库根目录的 [`../docs/`](../docs/)：

- [`../docs/game-design/`](../docs/game-design/)：已确认的设计基线；
- [`../docs/production/`](../docs/production/)：SDD 索引、规格与差距矩阵；
- [`../docs/technical/`](../docs/technical/)：各 Issue 的技术说明与实测证据。

`docs/` 留在仓库根目录，不属于 Godot 工程；不要把工程与文档混在一起扁平化。
