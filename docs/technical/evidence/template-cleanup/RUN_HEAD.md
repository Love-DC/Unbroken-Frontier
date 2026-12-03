# 模板清理交付记录（Issue #23 / PR #24）

## 2026-12-03 修订：保留可复用模板框架（当前有效状态）

本节覆盖并纠正下方第一轮清理记录中与当前分支不一致的部分。第一轮清理曾经删除了可复用菜单和插件，现已修订；**不能再把下方历史删除清单当成当前最终文件树**。

当前分支修订已恢复：

- 原有全部 `addons/` 目录：Maaack Game Template、Scene Loader、Music Controller、UI Sound Controller、Beehave、Dialogue Manager、Phantom Camera、GLoot、Plugin Updater、Clean Copy Examples，以及 VortarisECS。
- 原来启用的 9 个 Editor Plugins 和原有 Autoload 配置；GLoot 与 Clean Copy Examples 源码保留，但不默认启用。
- 主菜单、Controls / Inputs / Audio / Video / Game 设置页、暂停菜单、Credits 窗口、加载屏幕、主题资源。
- 殖民地场景中的 `PauseMenuController`：在世界内按 `Esc` 打开暂停菜单。
- 项目自己的主菜单场景：标题来自 `application/config/name`，按钮显示 **Enter Colony**，目标为 `res://scenes/game/colony_world.tscn`。没有恢复旧平台跳跃游戏的 GameState / LevelManager 启动流程。

仍然删除、不属于项目玩法的内容：

- Godot Logo / opening 开场；
- 示例平台跳跃游戏场景、Example Level 1–3 和 Press To Win / Lose；
- 教程、关卡选择、示例胜负结算和模板 end credits；
- 与当前项目无关的模板品牌展示素材。

工程默认入口现为 `res://scenes/menus/main_menu/main_menu.tscn`。暂停菜单的设置、返回主菜单和退出入口复用模板原实现；SceneLoader、音乐与 UI 音效控制器通过原 Autoload 重新接入。

**当前验证状态（2026-12-03，HEAD `7dc9340`）：** 已在本机 Godot 4.7.2 图形界面重跑，详细报告见 [PR24_VERIFICATION.md](PR24_VERIFICATION.md)。结论**部分通过**：工程导入、主菜单、五页设置、Credits、Enter Colony、殖民地全部功能、暂停/恢复的真实模拟状态、场景往返切换、7 个 Autoload、9 个启用插件、15 套共 819 条断言全部通过；同时发现 3 处本次恢复直接带来的问题尚待修复——**D1 殖民地暂停菜单定位越界（按钮被挤出屏幕）**、**D2 `game_options_menu.gd` 引用已删除的 `GameState` 导致解析失败**、**D3 Credits 引用 3 个不存在的 `res://assets/` 插画**。另有 3 项既有行为（回归脚本覆盖 `default` 存档、`power_grid.gd` 依赖未合并分支、首次导入缺 `.translation`）。这些均为**本地实跑**结果，GitHub Actions 没有对应 workflow run / status check，不能表述为 CI 通过。PR #24 保持 Draft，修复并复审前不建议合并。

**修复后复验（2026-12-03，HEAD `f267b00`）：** 针对上段 D1–D3 的 6 个修复提交已在本机重跑，报告见 [PR24_POSTFIX_VERIFICATION.md](PR24_POSTFIX_VERIFICATION.md)。D2、D3 已修复，15 套回归 819 条断言与工程导入通过；**D1 未修复**——`Esc` 打开暂停面板实测仍在 `(-128,-155)`，`e7acccc` 的居中预设比重挂载生效更早，按空父矩形求解后原地不动，按钮与三个确认弹窗都在屏幕外。此结论同样只是本地实跑，不是 CI 结果；修好 D1 前不建议合并。

**D1 修复后验证（2026-12-03，HEAD `98537f6`）：** D1 已修复，报告见 [PR24_D1_FIX_VERIFICATION.md](PR24_D1_FIX_VERIFICATION.md)。`pause_menu.gd` 在父类弹窗流程结束后多等一帧再应用居中预设，暂停面板实测 `(512,204) 256×312`、中心 `(640,360)`，五个按钮与三个确认弹窗全部居中可点，暂停冻结与 Resume 恢复、返回主菜单与二次进入均通过（GUI 100/100，另两次重跑各 100/100）；15 套回归 15/15 `exit=0`、819 条断言在**隔离用户数据环境**运行，真实存档 87 个文件指纹不变。仍是本地实跑，不是 CI 结果。

**本节为当前状态；下方原第一轮清理报告仅保留为历史记录。凡与本节冲突，均以本节为准。**

---

# 模板清理交付记录（Issue #23 / stacked PR）

**分支：** `chore/remove-template-shell`；原始清理提交基于 PR #22 head `f9ef9b4`，复审 `6157518894` 后合并 PR #22 head `ddbd0d7`（集成提交 `29ff036`），复审 `6158124615` 后再次合并 PR #22 head `b8fa995`（集成提交 `137e167`，含历史基线缓存 LRU）。
**Base：** `feat/issue-21-plant-ecology`（stacked PR，当前 head 已包含 PR #22 全部代码与证据）
**依赖：** [PR #22](https://github.com/Love-DC/Unbroken-Frontier/pull/22) 的植物生态代码原样保留，本分支只做工程身份、入口、模板删除、路径迁移与文档同步。复审指出的新增 `plant_history_view.gd` / `.uid` 已随最终 PR #22 代码迁入 `godot/scripts/world/`。
**引擎：** Godot `4.7.2.stable.official.ed1daf0bf`，Windows 10；二进制 `D:/工具/Godot_v4.7.2-stable_win64_console.exe`
**工作目录：** `E:/Unbroken-Frontier/godot`（原 `maaack's-game-template/`）

以下是**本地 Godot 实跑**结果。本仓库没有 GitHub Actions workflow run / status check，不能表述为 CI 通过。

## 清理前后入口

| | 工程目录 | 工程名 | `run/main_scene` | 启动后看到 |
|---|---|---|---|---|
| 前 | `maaack's-game-template/` | `Maaack's Game Template` | `res://scenes/opening/opening.tscn` | Godot Logo Opening → Maaack 主菜单 → `Example Level #1`（Press To Win / Lose） |
| 后 | `godot/` | `Unbroken Frontier` | `res://scenes/game/colony_world.tscn` | 直接进入殖民地原型：区块地形、2 名殖民者、摄像机、战争迷雾、地表矿与植物层，HUD 默认可见 |

新入口不是把 `colony_exploration_test.tscn` 改名：它单独写在 `godot/scenes/game/colony_world.tscn`，节点为根 `Node2D`（`scripts/dev/colony_exploration.gd`）+ `Camera2D` + `TileMapLayer` / `OreLayer` / `PlantLayer` + `ChunkStreamer` + 两个殖民者 + `HUD`；**不挂 `ExplorationDriver` 或任何测试 Driver**。

为了让正式入口自洽，只给两个已有脚本加了可选导出项（默认关闭，dev 场景行为不变）：

- `colony_exploration.gd`：`autoload_save_if_exists`，存档存在时在启动时走真实 `load_world()`；
- `exploration_hud.gd`：`always_visible`，正式入口默认显示 HUD。

## 删除清单与依赖依据

删除前逐项全仓搜索了 `.gd` / `.tscn` / `.tres` / `.godot` 与文档引用；模板场景树内部互相引用形成一个闭合集合，项目自有 `scripts/world/`、`scripts/ecs/`、`scripts/dev/`、`systems/`、`data/`、`spikes/` 与所有 `scenes/dev/*` 对其**零引用**。

| 删除内容 | 依据 |
|---|---|
| `scenes/opening/`、`scenes/menus/`、`scenes/windows/`、`scenes/loading_screens/`、`scenes/credits/`、`scenes/end_credits/` | 只被彼此、模板 `game.tscn` 和已删除的 `addons/maaacks_game_template` 引用；项目代码零引用 |
| `scenes/game/game.tscn`、`game_pixel_art_ui.tscn`、`levels/level_1..3`、`tutorials/`、`game/scripts/` | 模板 `LevelLoader` / `SceneLister` 流程；`Press To Win` / `Press To Lose` / Tutorial 都在这里；项目代码零引用 |
| `scripts/game_state.gd`、`level_state.gd`、`level_and_state_manager.gd`（含 `.uid`） | 只被上面模板场景与彼此引用；项目自己的存档状态由 `colony_state.gd` / `world_save.gd` 承担 |
| 插件：`maaacks_game_template`、`plugin_updater`、`maaacks_scene_loader`、`maaacks_music_controller`、`maaacks_ui_sound_controller`、`beehave`、`dialogue_manager`、`phantom_camera`、`gloot`、`clean_copy_examples` | 全仓引用只在 `project.godot`（autoload / plugin / 向导配置）与模板场景/插件互相之间；项目代码零引用。其 7 个 Autoload 与全部模板配置段一并删除 |
| `resources/themes/` 及其它模板资源目录、`media/`、`assets/{godot_engine_logo,git_logo,plugin_logo}` | 只被模板场景 / 模板文档 / 安装向导引用；项目代码零引用 |
| `icon.png`、`icon.png.import` | 模板默认图标，唯一引用是 `project.godot` 的 `config/icon`；没有已确认的项目图标，按用户规定移除引用并用 Godot 默认图标 |
| `godot/docs/`（模板使用文档）、`AGENTS.md`、`CONTRIBUTING.md`、`CODE_OF_CONDUCT.md`、`script_templates/`、`override.cfg` | 纯模板安装 / 投稿 / 编辑器模板内容；`override.cfg` 与 `project.godot` 的输入配置重复 |
| `project.godot` 中的 `[autoload]`、`[clean_copy_examples]`、`[internationalization]`、`[maaacks_*]`、`[plugin_updater]`、`config/icon` | 上述删除项的唯一活动配置入口 |

**保留的第三方插件：** 只有 `addons/vortarisecs`。它是 `scripts/ecs/vecs_backend.gd` 使用的 `VECS` 引擎单例提供者，且 `scripts/dev/auto_sweep.gd:35` 直接加载其 `ecs_overlay.tscn`。没有因为名字或"第三方"身份删除 ECS 插件，也没有重写它。

**保留的开发/测试资产：** `scenes/dev/*`、`scripts/dev/*`、`scripts/world/*`、`scripts/ecs/*`、`systems/`、`data/`、`spikes/` 全部保留，自动化测试可独立运行。

**保留的许可：** `LICENSE.txt` 与重写后的 `ATTRIBUTION.md`（只保留 Godot 与 VortarisECS 归因，并说明模板素材已删除）。

## 路径迁移

`git mv "maaack's-game-template" godot`，仓库根目录的 `docs/` 保持原位，没有把整个仓库扁平化。随后修正了 22 个已跟踪文档（各 Issue / MVP / SDD 的 RUN_HEAD、pr_description、review、spec 与 evidence 文档）和本地测试脚本 `.workbuddy/tmp/run_issue21_evidence.sh` 中的硬编码旧目录名。复审 `6157518894` 后，PR #22 后来新增的 `scripts/world/plant_history_view.gd` 与 `.uid` 也一并从旧目录迁移到 `godot/scripts/world/`；`chunk_streamer.gd` 和 `plant_ecology_driver.gd` 的 `preload("res://scripts/world/plant_history_view.gd")` 在新工程路径下保持有效。`git grep "maaack's-game-template"` 在已跟踪的活动配置/代码中返回 0 条；剩余命中都是明确的历史证据说明。`godot/` 内活动文件也不再含模板场景路径。历史截图说明里明确标注了"当时的 opening.tscn 已在模板清理中移除"。

## 验证命令与结果

| 检查 | 命令（工作目录 `E:/Unbroken-Frontier/godot`） | 结果 |
|---|---|---|
| 工程重新导入 | `Godot ... --headless --path . --editor --quit`（先删除 `.godot` 缓存） | `exit=0`，无 Missing Resource / Missing Script / Autoload 错误；日志 `godot_import.console.log` |
| 正式入口无头启动 | `Godot ... --headless --path . --quit-after 120` | `exit=0`，只有 `[vortarisecs] world created`；日志 `entry_headless.console.log` |
| 正式入口图形运行 | `Godot ... --path . --script res://scripts/dev/_capture_entry.gd -- <evidence>/entry_`（临时截图助手，跑完已删除，不进仓库） | `exit=0`；截图 `entry_startup.png`、`entry_running.png`，日志 `entry_capture.console.log` |
| 生态 / 存档 / 迷雾 / 回归 15 套 | `bash .workbuddy/tmp/run_issue21_evidence.sh`（脚本内 `PROJ=E:/Unbroken-Frontier/godot`） | 全部 `exit=0`，**819 条断言全绿**，见下 |

15 套结果（以清理后的 `godot/` 路径重新执行，不是沿用旧结果）：

| 套件 | 结果 |
|---|---|
| 生态 full / legacy / broken / shot | 116/116、12/12、8/8、7/7 |
| SDD-01 full / verify / broken / dup / shot | 75/75、5/5、4/4、2/2、7/7 |
| MVP-01 / SimulationClock / Navigation | 31 checks、27/27、31/31 |
| MVP-02A / 02B / 02C-A | 178/178、150/150、166/166 |

逐项日志与机器可读报告仍在 `docs/technical/evidence/issue-21/`（该目录的日志在本轮被同一套测试以新路径重写；JSON 报告从新的 `%APPDATA%/Godot/app_userdata/Unbroken Frontier/` 复制）。

这一轮新增的 5 条断言全部关于 PR #22 复审 `6158124615` 的历史基线缓存上限（`baseline_cache_*`）。合并 `137e167` 后，脚本树与 base（`feat/issue-21-plant-ecology`）逐文件比对只差两处有意的入口适配（`colony_exploration.gd` 的 `autoload_save_if_exists`、`exploration_hud.gd` 的 `always_visible`）和三个模板状态脚本的删除；没有把 PR #22 的功能改动重复引入一次。

## 证据文件

- `entry_startup.png`：正式入口启动后约 90 帧；`entry_running.png`：继续运行约 300 帧后的 HUD 与殖民地世界；
- `godot_import.console.log`、`entry_headless.console.log`、`entry_capture.console.log`：原始控制台输出；
- `docs/technical/evidence/issue-21/*.stdout.log` / `.stderr.log` / `eco_*.json`：15 套自动化测试的命令、退出码与结果。

## 已知边界

- 这是**原型入口**，不是正式主菜单/加载页/结算页/美术资产；按任务要求不做这些设计。
- 工程名改变后 Godot 的用户数据目录从 `.../Maaack's Game Template/` 变为 `.../Unbroken Frontier/`，所以旧的本地存档不会自动出现在新目录下。这是 Godot 按 `config/name` 分目录的行为，不属于代码回归；测试槽在新目录下重新生成并全部通过。
- 历史证据文档里出现的 `opening.tscn` 是对过去某次运行的记录，已加注说明；活动配置与默认启动流程不再引用它。
