# PR #24 本地验证报告：模板框架恢复后的完整回归（2026-12-03）

**验证对象：** [PR #24](https://github.com/Love-DC/Unbroken-Frontier/pull/24) — `chore/remove-template-shell` → `feat/issue-21-plant-ecology`（Draft）
**验证方式：** 本机 Godot 4.7.2 **图形界面实跑** + 15 套原有自动化回归
**结论：** **部分通过**。界面、殖民地、暂停/恢复语义、场景切换与 15 套回归全部通过；但发现 1 个界面定位缺陷、1 个设置页脚本解析失败、1 组 Credits 缺失资源，**暂不建议合并**。

> 本仓库没有针对该分支的 GitHub Actions workflow run / status check。以下全部是**本地实跑**结果，不代表 CI 通过。

---

## 1 环境与实测对象

| 项目 | 值 |
|---|---|
| 测试日期 | 2026-12-03（UTC+8，本地时间 04:55–05:15） |
| 操作系统 | Windows 10.0.26300.9974 |
| 引擎 | Godot `4.7.2.stable.official.ed1daf0bf`（`D:/工具/Godot_v4.7.2-stable_win64_console.exe`） |
| 实测 HEAD | `7dc9340175f62421da88f21f21c9c5ba3783c74d`（`docs: clarify validation predates framework restoration`） |
| 分支 | `chore/remove-template-shell`（= PR #24 head；base `feat/issue-21-plant-ecology` `b8fa995`） |
| 工程目录 | `godot/`（`config/name="Unbroken Frontier"`，`run/main_scene="res://scenes/menus/main_menu/main_menu.tscn"`） |
| 工作方式 | 独立 git worktree `E:/Unbroken-Frontier-pr24`，原工作区 `E:/Unbroken-Frontier` 未被切换或修改 |

验证前 `git fetch origin --prune`，`origin/chore/remove-template-shell` 由 `439ab66` 前进到 `7dc9340`（新增 `0c4c458` 恢复框架 + 3 个文档提交）。本次测的就是新 head，不是旧的 `439ab66`。

## 2 验证方法

- **真实图形窗口**：以 `--path .` 启动，不传 `--headless`，走 `project.godot` 的默认入口，真实 OpenGL 渲染。
- **真实控件交互**：通过 `Viewport.push_input()` 注入鼠标移动/按下/抬起与 `Esc` 按键，由控件自身处理，不直接调用按钮回调。点击目标用控件的 `get_global_rect()` 计算。
- **实时状态采样**：暂停/恢复不看菜单是否出现，而是采样 `simulation_clock.world_time`、`colonist_positions()`、`get_fog_stats()["total_newly_revealed"]` 与 `get_tree().paused`。
- **截图**：`get_viewport().get_texture().get_image().save_png()`，1280×720，即真实渲染帧。
- 驱动为**临时 autoload**，验证结束后已删除（`godot/verify_tmp/` 已移除，`project.godot` 已按备份还原，`git status` 只剩新增证据文件）。

### 数据安全

- 验证前整目录备份 `user://`（`%APPDATA%/Godot/app_userdata/Unbroken Frontier`，16 MB）到 `E:/UF-verify-backup/userdata-20261203-045610`。
- 记录默认存档校验和：`c69b5c6ec9db58657652d5895d1f0fb5`。
- 回归套件结束后发现该文件被改写（见 **D4**），已从备份恢复，校验和回到 `c69b5c6e…`。其余存档槽位名称集合与备份一致。

## 3 工程导入

删除 `godot/.godot` 后连续两次 `--headless --editor --quit`，两次 **exit=0**（日志 `pr24_import.log`、`pr24_import2.log`）。

| 检查项 | 第一次导入 | 第二次导入 |
|---|---|---|
| `menus_translations.*.translation` 缺失 | 8 条 ERROR | 0 |
| `game_options_menu.gd` 解析失败 | 1 条 SCRIPT ERROR | 1 条（持续） |
| `power_grid.gd` 解析失败 | 3 条 SCRIPT ERROR | 3 条（持续，既有问题） |
| Missing Resource（场景/脚本/UID） | 无 | 无 |
| Autoload 初始化错误 | 无 | 无 |
| 插件加载 | 9 个启用插件无报错 | 同 |

- 翻译错误是**首次导入专有**：`.translation` 由 `menus_translations.csv` 导入生成，且被 `godot/.gitignore:11 *.translation` 忽略，所以新克隆首次启动时 `project.godot` 里列出的 4 个语言文件尚不存在；导入一次后即消失。
- `power_grid.gd` 的 `power_supply()/power_demand()/is_power_conduit()` 缺失**不是本 PR 引入**：该文件与同样的报错在 base `b8fa995` 的 `maaack's-game-template/scripts/world/` 下已存在，且全仓无任何场景/脚本引用它（依赖未合并的 `feat/mvp-02c-b-power-grid`）。

## 4 主菜单与界面（图形界面实跑）

驱动共 75 项断言，**74 通过 / 1 失败**（失败项为 D1，见 §7）。原始数据：`pr24_gui_report.json`、`pr24_gui_console.log`。

| 验证项 | 结果 | 证据 / 说明 |
|---|---|---|
| 默认启动显示 Unbroken Frontier 主菜单 | 通过 | `pr24_01_main_menu.png`；标题取自 `application/config/name` |
| 无 Godot Logo Opening | 通过 | 当前场景即 `MainMenu`，无 opening 节点 |
| 无模板示例游戏 / Example Level | 通过 | 菜单树内无 `Example Level*` 节点 |
| Enter Colony 按钮 | 通过 | 文本严格为 `Enter Colony` |
| Options / Credits / Exit 按钮 | 通过 | 三个按钮均存在且可见 |
| 按钮文本语言 | **与预期不同** | 系统 locale 为 `zh_CN`，模板翻译生效，显示为「选项 / 致谢 / 退出」；`Enter Colony` 为场景内硬编码，保持英文。见 D6 |
| 点击 Enter Colony 进入殖民地 | 通过 | 经 `SceneLoader.load_scene()` → loading screen → `ColonyWorld` |
| Options 打开 | 通过 | `MainMenuOptionsWindow` |
| Options 五个标签页 | 通过 | `["Controls", "Inputs", "Audio", "Video", "Game"]`，逐页截图 |
| Controls 页 | 通过 | `pr24_02_options_tab0_controls.png`：键位表 + Reset |
| Inputs 页 | 通过 | `pr24_02_options_tab1_inputs.png` |
| Audio 页 | 通过 | `pr24_02_options_tab2_audio.png` |
| Video 页 | 通过 | `pr24_02_options_tab3_video.png` |
| Game 页 | **部分通过** | 页面可打开、Reset 会弹出 Yes/No 确认（`pr24_02b_game_reset_confirm.png`），但 `game_options_menu.gd` 解析失败，见 D2 |
| Options 关闭（Back） | 通过 | 窗口隐藏 |
| Credits 打开/滚动/关闭 | **部分通过** | `pr24_03_credits.png`：文本与滚动正常，但 3 个 logo 纹理 404，见 D3 |
| Exit 操作 | 通过 | 暂停菜单 Exit Game → 确认 → 进程退出码 `0`（`pr24_11_exit_confirm.png`） |

## 5 殖民地与暂停/恢复

| 验证项 | 结果 | 证据 / 说明 |
|---|---|---|
| 区块地形与无限流送 | 通过 | `active_chunks=49`、`generated=33`、`disk_hits=16`、`budget_exceeded=0` |
| 殖民者显示与移动 | 通过 | 2 名；移动命令后 `(24,24) → (72,24)` |
| 摄像机 | 通过 | `Camera2D` `enabled=true` |
| 战争迷雾 | 通过 | `explored_tiles=314`、`visible_tiles=314`、视半径 8 |
| 矿物与植物覆盖层 | 通过 | `ore_overlay_attached=true`、`plant_overlay_attached=true`；`pr24_04_colony.png` |
| HUD | 通过 | `always_visible=true`，面板内容完整刷新 |
| 默认存档加载 | 通过 | 存档 `world_time=2.674`、`modified_chunks=17`；进入后运行约 2.3 s 采样到 `world_time=4.994`，且 `disk_hits=16`（新世界应为 0）→ 走的是真实 `load_world()` 路径 |
| Esc 打开暂停菜单 | 通过 | `PauseMenu` 可见，`get_tree().paused=true` |
| 暂停时模拟时间停止 | 通过 | `world_time 4.994 → 4.994`（间隔 1.2 s） |
| 暂停时殖民者移动停止 | 通过 | `(72,24) → (72,24)` |
| 暂停时世界推进停止 | 通过 | `total_newly_revealed 325 → 325` |
| 暂停中打开 Options | 通过 | `PauseMenuOptionsWindow`，5 个标签页可切换（`pr24_06_pause_options.png`） |
| 关闭 Options 后仍保持暂停 | 通过 | `world_time=4.994` 不变 |
| Resume 恢复模拟 | 通过（含回退） | 见 D1：Resume 按钮被布局缺陷推出屏幕，点击落空，改用同一关闭路径的 `Esc` 后 `paused=false`，`world_time 5.549 → 6.560` |
| 暂停菜单返回主菜单 | 通过 | 弹确认 → `SceneLoader` → `MainMenu`（`pr24_08/09`） |
| 二次进入殖民地 | 通过 | 再次进入 `ColonyWorld`，`active_chunks>0`（`pr24_10`） |
| 暂停菜单本体可见性 | **失败** | 面板 rect `(-128,-155) 256×312`，只有左上角碎片可见（`pr24_05_pause_menu.png`），见 D1 |

## 6 插件与 Autoload

| 检查项 | 结果 |
|---|---|
| Autoload 实例化 | 通过：`SceneLoader`、`MusicController`、`UISoundController`、`BeehaveGlobalMetrics`、`BeehaveGlobalDebugger`、`DialogueManager`、`PhantomCameraManager` 全部存在于 `/root` |
| 启用插件（9 个） | 通过：beehave、dialogue_manager、maaacks_game_template、maaacks_music_controller、maaacks_scene_loader、maaacks_ui_sound_controller、phantom_camera、plugin_updater、vortarisecs，`plugin.cfg` 全部存在 |
| 源码保留但未启用 | 通过：`gloot`、`clean_copy_examples` 目录与 `plugin.cfg` 存在，未在 `editor_plugins/enabled` 中（符合预期） |
| SceneLoader 场景切换 | 通过：主菜单→殖民地→主菜单→殖民地，四次切换均成功 |
| 音频总线 | 通过：`Master / Music / SFX / _BlendMusic`（`_BlendMusic` 由 MusicController 运行时创建） |
| 音乐 / UI 音效控制器 | 通过（仅初始化）：无初始化错误；**但仓库内没有任何音频文件**（无 `.ogg/.wav/.mp3`），因此"是否真的发声"无法验证。这不是本次框架恢复造成的缺失，模板示例音频从未随框架一起恢复 |
| 未接入玩法的插件 | 仅做源码/配置完整性检查，不强行造演示 |

## 7 未通过项与缺陷

### D1 殖民地暂停菜单定位越界（**本 PR 引入**，阻断项）

- **现象**：在殖民地按 `Esc`，暂停面板出现在屏幕左上角之外，只有「选项 / 退出游戏"」等碎片可见；Resume / Exit 等按钮中心落在负坐标，鼠标点不到。确认弹窗（返回主菜单、退出游戏）同样贴在左上角。
- **实测**：`get_global_rect()=[P:(-128,-155), S:(256,312)]`，`anchors=(0.5,0.5,0.5,0.5)`，父节点 `/root/ColonyWorld/PauseMenuPopupParent`（CanvasLayer）。
- **根因**：`PauseMenuController` 把 `scenes/windows/pause_menu.tscn` 加到 `get_tree().current_scene`。模板里那个根节点是全屏 `Control`，锚点区域非零；本项目 `colony_world.tscn` 根节点是 `Node2D`，面板首次布局时锚点区域为 0，之后被 reparent 到 `PopupParent` 也没有触发布局重算，于是 `offset ≈ -128/-155` 被当成左上角绝对坐标。对比：主菜单 Options / 暂停内 Options 窗口用的是 `anchors_preset=15` 全屏锚点，所以显示正常。
- **诊断证据**：同一 scene 内执行 `set_anchors_and_offsets_preset(Control.PRESET_CENTER)` 后矩形立即变为 `(512,204) 256×312`，Resume 点击随即成功（`DIAG after PRESET_CENTER`）。
- **最小修复方向**（未实施）：给暂停菜单一个 `Control` 父级——例如在 `colony_world.tscn` 增加全屏 `CanvasLayer/Control` 并用项目侧子类把菜单挂进去；或把 `pause_menu.tscn` 根改成全屏锚点 + 内部 `CenterContainer`。两种都在 `godot/` 项目侧，不动 addon。

### D2 `Game` 设置页脚本解析失败（**本 PR 引入**）

- **现象**：导入与每次启动都打印
  `SCRIPT ERROR: Parse Error: Identifier "GameState" not declared in the current scope. at: GDScript::reload (res://scenes/menus/options_menu/game/game_options_menu.gd:4)`。
- **影响**：`scenes/menus/options_menu/game/game_options_menu.gd` 只有 4 行，功能是 `GameState.reset()`；脚本加载失败导致 `[connection ... method="_on_ResetGameControl_reset_confirmed"]` 无法绑定。Reset 的 Yes/No 只是 `reset_game_control.gd` 的 UI 行为，"重置游戏"没有真实语义（本项目已经没有模板的 `GameState` 自动加载）。
- **根因**：恢复模板 Options（含 Game 页）时一并恢复了该页脚本，但项目刻意没有恢复模板的 `GameState` / `LevelManager`。
- **最小修复方向**（未实施）：删除 Game 页（`master_options_menu_with_tabs.tscn` 去掉第 5 个 tab）或把脚本改成项目自有语义，二选一。

### D3 Credits 缺失 3 个 logo 纹理（**本 PR 引入**）

- **现象**：打开 Credits 时每次打印 3 组
  `ERROR: Resource file not found: res://assets/git_logo/Git-Logo-2Color.png`（另有 `assets/plugin_logo/logo.png`、`assets/godot_engine_logo/logo_vertical_color_dark.png`），单次运行共 15 条。
- **来源**：`godot/scenes/credits/credits_label.tscn:17,35,46` 的 `[img]` 标签引用 `res://assets/...`，而 `godot/assets/` 目录不存在。
- **影响**：Credits 文本与滚动正常，只是三处插图缺失；不阻断流程。
- **附带**：正文里的 `**加粗**` 标记未渲染（Label 未启用 BBCode），显示为字面星号。
- **最小修复方向**（未实施）：补 3 个 logo 到 `godot/assets/`，或删掉 `[img]` 标签；`**` 要么启用 bbcode，要么去掉标记。

### D4 回归脚本会覆盖玩家的 `default` 存档（**脚本既有行为，非本 PR 引入**）

- **现象**：`run_issue21_evidence.sh` 的 `mvp01_auto` 用默认槽位启动 `colony_exploration_test.tscn`，运行后 `user://saves/default/world.json` 被改写（440452 → 440839 字节，植物高度与 `world_time` 变化）。
- **处理**：已从备份恢复，校验和与验证前一致。
- **建议**：给该步骤加 `--uf-save-slot=mvp01_auto`，或在脚本里把 `default` 槽位先备份再还原。

### D5 `power_grid.gd` 解析错误（**既有问题，非本 PR 引入**）

`godot/scripts/world/power_grid.gd` 引用 `BuildingTypes.power_supply()/power_demand()/is_power_conduit()`，这些函数在 base `b8fa995` 的 `building_types.gd` 中也不存在；同文件在 base 的旧路径下同样报错，且全仓无引用。属于未合并的 `feat/mvp-02c-b-power-grid` 遗留，本次不扩大范围处理。

### D6 首次导入的翻译缺失（模板既有行为）

新克隆首次 `--editor --quit` 会报 8 条 `.translation` 缺失（`*.translation` 被 gitignore，需由 CSV 导入生成）。第二次导入归零。若直接双击运行游戏而未先导入，这 8 条错误会出现在运行时日志里。

## 8 15 套原有自动化回归

脚本：`.workbuddy/tmp/run_issue21_evidence.sh` 的等价版本，仅把 `PROJ` 指向 PR #24 工作树（`E:/Unbroken-Frontier-pr24/godot`）、输出改到 `pr24_regression/`；**测试参数、断言、预期值一律未改动**。

| # | 套件 | 退出码 | 结果 | 断言数 |
|---|---|---|---|---|
| 1 | 植物生态 full | 0 | `[ECO_RESULT] total=116 failed=0 ok=true` | 116 |
| 2 | 植物生态 legacy（旧存档） | 0 | `[ECO_LEGACY] total=12 failed=0 ok=true` | 12 |
| 3 | 植物生态 broken（损坏存档） | 0 | `[ECO_BROKEN] total=8 failed=0 ok=true` | 8 |
| 4 | 植物生态 shot（截图模式） | 0 | `[ECO_SHOT] total=7 failed=0 ok=true` | 7 |
| 5 | SDD-01 自主工作 full | 0 | `[WORK_RESULT] ok=true passed=75/75 mode=full` | 75 |
| 6 | SDD-01 verify（存档往返） | 0 | `[WORK_RESULT] ok=true passed=5/5 mode=verify` | 5 |
| 7 | SDD-01 broken | 0 | `[WORK_RESULT] ok=true passed=4/4 mode=broken` | 4 |
| 8 | SDD-01 duplicate id | 0 | `[WORK_RESULT] ok=true passed=2/2 mode=dup` | 2 |
| 9 | SDD-01 shot | 0 | `[WORK_RESULT] ok=true passed=7/7 mode=shot` | 7 |
| 10 | MVP-01 殖民地探索 | 0 | `[MVP01_RESULT] ok=true checks=31` | 31 |
| 11 | SimulationClock | 0 | `[CLOCK_RESULT] ok=true passed=27/27 mode=full` | 27 |
| 12 | 导航 | 0 | `[NAV_RESULT] ok=true passed=31/31` | 31 |
| 13 | MVP-02A 持久化/流送 | 0 | `[MVP02A_PERSISTENCE_RESULT] ok=true passed=178/178` | 178 |
| 14 | MVP-02B 地表矿循环 | 0 | `[MVP02B_ORE_RESULT] ok=true passed=150/150` | 150 |
| 15 | MVP-02C-A 建造/研究 | 0 | `[MVP02C_A_RESULT] ok=true passed=166/166` | 166 |
| | **合计** | **15/15 exit=0** | **全部 ok=true** | **819** |

- 15 份 `*.stderr.log` 中 **0 条 `SCRIPT ERROR` / `Parse Error`**。
- stderr 里的 `ERROR:` 行均为**用例故意构造的失败路径**（`WorldSave:eco_bad_*` / `clock_bad` 载入拒绝、`duplicate colonist id`、`save slot could not be loaded`）以及 Beehave 调试器的 `Capture not registered: 'beehave'`，与断言 `ok=true` 一致，不是真实失败。
- 断言总数 819 与 PR #22 分支上的记录一致，没有删减断言、跳过用例或修改预期值。

## 9 证据清单

目录：`docs/technical/evidence/template-cleanup/`

| 文件 | 内容 |
|---|---|
| `pr24_import.log` / `pr24_import2.log` | 两次完整导入控制台日志（含 `exit=`） |
| `pr24_gui_run.log` | 图形界面验证完整控制台日志（含全部 `[VERIFY]` 与错误） |
| `pr24_gui_console.log` / `pr24_gui_report.json` | 驱动逐项断言（74/75）与失败项 |
| `pr24_01_main_menu.png` | 主菜单（无开场、四项按钮、标题） |
| `pr24_02_options_tab0..4_*.png` | Controls / Inputs / Audio / Video / Game 五页 |
| `pr24_02b_game_reset_confirm.png` | Game 页 Reset 的 Yes/No 确认 |
| `pr24_03_credits.png` | Credits 正文与缺失插图 |
| `pr24_04_colony.png` | 殖民地：地形/殖民者/迷雾/矿植层/HUD |
| `pr24_05_pause_menu.png` | **D1 证据**：暂停面板被挤出屏幕 |
| `pr24_06_pause_options.png` | 暂停中 Options（5 页） |
| `pr24_07_resumed.png` | Resume 后世界继续推进 |
| `pr24_08_main_menu_confirm.png` | **D1 证据**：确认弹窗同样贴左上角 |
| `pr24_09_main_menu_again.png` | 返回主菜单 |
| `pr24_10_colony_second_entry.png` | 二次进入殖民地 |
| `pr24_11_exit_confirm.png` | Exit 确认（确认后进程退出码 0） |
| `pr24_regression/*.stdout.log` / `*.stderr.log` | 15 套回归的原始输出与退出码 |

## 10 限制与未覆盖

- 全部为**本地 Windows 单机**结果，不是 CI；没有 GitHub Actions 证据。
- **音频只验证到初始化与总线**：仓库没有音频素材，无法验证实际播放。
- 未接手柄；未做多分辨率/窗口缩放测试（暂停菜单缺陷在其它分辨率下同样存在，但未逐尺寸验证）。
- 未验证导出包（export preset）行为。
- 未针对 D1–D3 提交代码修复：本轮按要求先完成验证、定位与最小修复方案，把改动留给独立复审决定。

## 11 结论与建议

**部分通过。** 模板框架恢复整体是成功的：主菜单、五页设置、Credits、SceneLoader 场景切换、音乐/UI 音效控制器、7 个 Autoload、9 个启用插件、殖民地全部功能、暂停/恢复的**真实模拟状态**，以及 15 套共 819 条断言全部通过。

但在合并前应先处理三处恢复带来的直接问题：

1. **D1 暂停菜单越界**（阻断：Resume/Exit 点不到，玩家无法正常暂停）；
2. **D2 Game 设置页脚本解析失败**（阻断：持续 SCRIPT ERROR，重置无真实语义）；
3. **D3 Credits 三处插画 404**（非阻断，但属可见缺失）。

D4–D6 是既有行为，建议单独处理。PR #24 保持 open / Draft，不做合并，等待独立复审。
