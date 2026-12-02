# PR #24 修复后本地复验（POSTFIX）

**验证对象：** `chore/remove-template-shell` @ `f267b00cd51ad53db81748960e0b5c54862e17c2`
**验证日期：** 2026-12-03
**引擎：** Godot `4.7.2.stable.official.ed1daf0bf`（`Engine.get_version_info().string` = `4.7.2-stable (official)`）
**系统：** Windows `10.0.26300.9974`（窗口 1280×720）
**性质：** 本地真实图形窗口实跑 + 本地 headless 回归。**不是 GitHub Actions 结果**，本 PR 也没有对应的 CI 运行。

## 结论

**部分通过。** D2（Game 页 `GameState` 解析错误）与 D3（Credits 缺失图片 / 字面 Markdown）已修复；工程导入、主菜单、五个设置页、Credits、殖民地、场景往返、退出以及 15 套回归（819 条断言）全部通过。

**但 D1 未修复。** 在真实 `Esc → PauseMenuController.pause()` 路径下，暂停面板仍然渲染在 `(-128, -155)`（256×312），只有左上角碎片可见，`继续 / 重新开始 / 选项 / 主菜单 / 退出游戏` 全部在屏幕外，无法用鼠标点击；三个确认弹窗同样落到屏幕外。`e7acccc` 新增的 `_popup_open_coroutine()` 重写确实被执行了，但执行时机早于重挂载生效，套用的居中预设按空父矩形计算，最终只是把偏移量改写成 `(-768, -515)`，面板位置没有移动。

因此：**本轮不建议合并 PR #24**，D1 需要重新修。

## 1. 工作区与 HEAD

- 目标 HEAD `f267b00` 就是 fetch 后的分支 head（未再前进）：`git rev-parse origin/chore/remove-template-shell` = `f267b00cd51ad53db81748960e0b5c54862e17c2`。
- 使用独立 worktree `E:/Unbroken-Frontier-pr24`（原工作区 `E:/Unbroken-Frontier` 停在 `feat/issue-21-plant-ecology`，未切换、未改动，`git status` 干净）。
- worktree 起点 `8465ad5`（上一轮证据提交），`git checkout -B chore/remove-template-shell f267b00` 前进 6 个提交后开始验证。
- 本轮只验证，未修改任何产品代码；验证用的临时 autoload 驱动在验证后删除，`project.godot` 已还原（`git diff` 为空）。
- 本轮新增的提交只有本报告与证据文件。

被测的 6 个修复提交：

| 提交 | 内容 |
| --- | --- |
| `e7acccc` | `pause_menu.gd` 增加 `_popup_open_coroutine()` 重写，重挂载后重设居中 |
| `cef8432` | `game_options_menu.gd` 去掉 `GameState.reset()` 依赖 |
| `6198da8` | `game_options_menu.tscn` 去掉 `ResetGameControl`，改为空状态 Label |
| `0edb28a` | `credits_label.tscn` 删除 3 个缺失 `res://assets/` 图片及旧文本 |
| `d32f952` / `f267b00` | `ATTRIBUTION.md` 去掉不支持的 `**` 强调 |

## 2. 工程导入

删除 `godot/.godot` 后 `--headless --editor --quit`，连续导入两次。

| 项目 | 第一次（冷导入） | 第二次（稳态） |
| --- | --- | --- |
| 退出码 | 0 | 0 |
| `SCRIPT ERROR` | 6（全部 power_grid） | 3（全部 power_grid） |
| `ERROR:` | 1（power_grid 加载失败） | 1（同上） |
| `Resource file not found` | 0 | 0 |
| Missing Script / Missing Resource | 0 | 0 |
| Autoload 初始化错误 | 0 | 0 |
| `GameState` 解析错误 | **0** | **0** |

- 日志：`postfix_import1.log`、`postfix_import2.log`。
- 唯一残留错误是已知既有问题：`scripts/world/power_grid.gd:53-55` 调用 `BuildingTypes.power_supply()/power_demand()/is_power_conduit()`，这些函数只存在于未合并的 `feat/mvp-02c-b-power-grid`。与本次修复无关，按要求未扩大范围处理。
- 导入日志里唯一的 `GameState` 字样是全局类名 `GameStateExample`（模板示例类），不是已删除的 singleton，没有报错。
- 首次冷导入没有出现上一轮记录过的 `.translation` 缺失告警（CSV 在同一次导入内完成 reimport）。

## 3. 界面验证（真实图形窗口）

驱动通过 `get_viewport().push_input()` 投递真实鼠标/键盘事件，按钮由 GUI 自己命中测试，不走 `emit_signal`。共 75 条断言，72 条通过，3 条失败（全部属于 D1）。

### 3.1 主菜单（全通过）

- 默认启动场景 `res://scenes/menus/main_menu/main_menu.tscn`，标题 `Unbroken Frontier`。
- 无 Godot Logo Opening、无示例关卡（`scene_file_path` 不含 `examples`）。
- Enter Colony / Options / Credits / Exit 四个按钮可见。
- 截图：`postfix_01_main_menu.png`。

### 3.2 Options 五页（全通过）

- 鼠标点击标签依次切换 Controls / Inputs / Audio / Video / Game，五次 `current_tab` 均命中。
- 截图：`postfix_02_options_tab0_controls.png` … `postfix_02_options_tab4_game.png`。
- 说明：`返回` 按钮位于窗口左下角 `(16, 673)`，是模板全屏弹窗的既有版式，功能正常，未列入失败项。

### 3.3 D2 — Game 页（已修复）

- 页面显示 `No game-specific settings are available yet.`（`EmptyState` Label），无 `ResetGameControl` 节点，无任何 `Reset / 重置` 按钮。
- `game_options_menu.gd` 正常挂载、解析（无 `GameState` Parse Error）。
- 截图：`postfix_02_options_tab4_game.png`。

### 3.4 D3 — Credits（已修复）

- 文本从 `res://ATTRIBUTION.md` 载入：1864 字符 / 40 行，包含 `Unbroken Frontier`。
- 无字面 `**`、无 `__`、无 `![`、无 `[img`。
- 文本高度 1029 > 视口 645，可滚动；鼠标滚轮推动 `VScrollBar.value 0 → 242`。
- 一次运行内 `Resource file not found` = 0；导入两份日志中 `res://assets/` 引用为 0。
- 截图：`postfix_03_credits.png`、`postfix_03b_credits_scrolled.png`。

## 4. D1 暂停菜单（未修复，阻断）

### 4.1 实测

真实路径：图形窗口进入殖民地 → 投递 `KEY_ESCAPE` → `PauseMenuController._unhandled_input()` → `pause_menu.show()`。

```
pause menu rect=[P: (-128.0, -155.0), S: (256.0, 312.0)]
parent=/root/ColonyWorld/PauseMenuPopupParent  parent_class=CanvasLayer
offsets=(-768.0,-515.0,-512.0,-203.0)  anchors=(0.50,0.50,0.50,0.50)
script=res://scenes/windows/pause_menu.gd
base=res://addons/maaacks_game_template/base/nodes/windows/popup_window_panel.gd
```

- 面板只有左上角碎片在屏幕内（截图 `postfix_05_pause_menu.png`，可见“项 / 菜单 / 游戏”三个字的残片），`继续` 按钮中心在 `(0, -76.5)`，鼠标无法点击。
- 同一现象在第二次进入殖民地时完全复现（`postfix_10_colony_second.png` 之后的同段日志），不是首次进入的偶发。
- 面板内三个确认弹窗同样越界（在面板仍越界时测得）：

| 弹窗 | rect | 在视口内 |
| --- | --- | --- |
| RestartConfirmation | `(-80, -137.5) 160×277` | 否 |
| MainMenuConfirmation | `(-110, -267.5) 220×537` | 否 |
| ExitConfirmation | `(-80, -198.5) 160×399` | 否 |

### 4.2 根因（附证据）

`e7acccc` 的重写确实被调用了（`pause_menu.gd` 覆盖 `_popup_open_coroutine`，`has_method` 为 true），但它在重挂载**尚未真正生效**时执行：

- 运行时偏移量 `-768 = -128 − 0.5×1280`、`-515 = -155 − 0.5×720`，正是 `set_offsets_preset(PRESET_CENTER)` 在**父可锚定矩形为空**（仍是 0×0 的 `ColonyWorld` Node2D）时算出的目标位置 `-128/-155`，再按 CanvasLayer 的 0.5 锚点折算成偏移的结果。
- 也就是说：居中预设按 0×0 父矩形求解，随后锚点按 1280×720 解析，两者相互抵消，面板回到 `(-128, -155)` 原地。
- 面板已经在 `PauseMenuPopupParent`（CanvasLayer）下，`anchorable_rect` 此时应是视口；只要在重挂载真正生效后再调一次同样的 API，就能得到正确结果：

```
DIAG manually recentered the pause popup: rect=[P: (512.0, 204.0), S: (256.0, 312.0)]
```

`(512,204)` 即 1280×720 居中，截图 `postfix_05b_pause_menu_manual_center.png` 显示面板完整居中、六个按钮全部可点。

**最小修复方向（本轮未实施，交独立审查）：** 把重设居中的动作推迟到 `PopupWindowPanel._reparent_coroutine()` 真正完成、Control 的父 CanvasItem 已更新之后（例如重挂载完成后下一帧再 `set_anchors_and_offsets_preset(PRESET_CENTER)`，或把居中逻辑放进基类重挂载完成回调统一处理）。本轮只证明「延后调用有效」，具体延后方式需要作者验证，不要直接照搬。

### 4.3 复位后的交互验证（DIAG，不代表已提交代码可用）

由于越界状态下按钮点不到，为了区分「按钮逻辑坏了」还是「只是放错位置」，在记录 D1 失败后手工调用一次 `set_anchors_and_offsets_preset(PRESET_CENTER)`，再继续用真实鼠标点击。以下结果**必须在“面板已手工复位”的前提下理解**：

- 暂停冻结（真实状态采样，1.2 s）：`world_time 6.068 → 6.068`；Colonist0 `(129.76, 24) → (129.76, 24)`；`explored 349 → 349`、`newly_revealed 349 → 349`。
- 暂停中打开 Options：窗口打开（全屏 1280×720），关闭后仍 `paused=true`，`world_time 6.068 → 6.068`。
- **真实鼠标点击 Resume**（未使用 Esc 代替）：`paused=false`，面板隐藏；`world_time 6.581 → 7.588`；重新下达移动命令后殖民者 `(262.02,24) → (207.33,24)`。
- 重新开始确认弹窗在 `(560, 298) 160×123`，视口内；取消后仍暂停。
- 主菜单确认弹窗 `(530, 298) 220×123`，确认后回到主菜单且 `paused=false`。
- 主菜单 Exit 确认弹窗 `(490, 280) 300×160`，取消后停留在主菜单。
- 第二次进入殖民地后 Exit 确认弹窗 `(560, 298) 160×123`；确认后进程以 `exit=0` 结束（日志最后一行是确认点击，没有 watchdog 失败行）。

## 5. 殖民地基础功能

- 区块流送：`active_chunks=49`、`loaded=49`、`disk_hits=16`。
- 殖民者 2 名，可选中、可移动（真实 `command_selected_move` 路径，速度 96 px/s）。
- 摄像机 current；HUD 存在；OreLayer / PlantLayer 覆盖层挂载。
- 迷雾：`explored=314`、`newly_revealed=314`（随后随移动增长到 349）。
- 默认存档按真实 `autoload_save_if_exists` 路径加载：进入后 `world_time=4.941`（存档内 2.674，加载后经过约 2 s 运行）。

## 6. 15 套自动化回归

未修改断言、参数或预期值；唯一的数据参数调整是为 `mvp01_auto` 增加 `--uf-save-slot=mvp01_auto`（隔离存档槽，见第 7 节）。原始 stdout/stderr 在 `postfix_regression/`。

| # | 套件 | 命令要点 | 退出码 | 断言 |
| --- | --- | --- | --- | --- |
| 1 | 植物生态 full | `plant_ecology_test` `--uf-eco-mode=full` | 0 | 116/116 |
| 2 | 植物生态 legacy | `--uf-eco-mode=legacy`（slot `eco_legacy`） | 0 | 12/12 |
| 3 | 植物生态 broken | `--uf-eco-mode=broken`（slot `eco_broken`） | 0 | 8/8 |
| 4 | 植物生态 shot | `--uf-eco-mode=shot` | 0 | 7/7 |
| 5 | SDD-01 autonomous work full | `--uf-work-mode=full` | 0 | 75/75 |
| 6 | SDD-01 verify | `--uf-work-mode=verify` | 0 | 5/5 |
| 7 | SDD-01 broken | `--uf-work-mode=broken` | 0 | 4/4 |
| 8 | SDD-01 duplicate | `autonomous_work_duplicate_test` `--uf-work-mode=dup` | 0 | 2/2 |
| 9 | SDD-01 shot | `--uf-work-mode=shot` | 0 | 7/7 |
| 10 | MVP-01 | `colony_exploration_test` `--uf-mvp-auto --uf-save-slot=mvp01_auto` | 0 | 31/31 |
| 11 | SimulationClock | `--uf-clock-mode=full` | 0 | 27/27 |
| 12 | Navigation | `navigation_test` | 0 | 31/31 |
| 13 | MVP-02A | `persistence_test` `--uf-persist-mode=full` | 0 | 178/178 |
| 14 | MVP-02B | `ore_loop_test` `--uf-ore-mode=full`（slot `mvp02b_ore`） | 0 | 150/150 |
| 15 | MVP-02C-A | `building_research_test` `--uf-02c-mode=full`（slot `mvp02c_a`） | 0 | 166/166 |

**合计：15/15 退出码 0，819/819 断言通过，0 失败。** 15 份 stderr 中 `SCRIPT ERROR` / `Parse Error` / `Resource file not found` 计数均为 0。

## 7. 存档安全

- 运行前备份：`%APPDATA%/Godot/app_userdata/Unbroken Frontier` → `E:/UF-verify-backup/postfix-20261203-053345`。
- 默认存档运行前 MD5：`c69b5c6ec9db58657652d5895d1f0fb5`。
- 图形验证与 GUI 进入殖民地**没有**写入默认槽位（会话结束未落盘）。
- **回归扫描后默认存档被改写**：MD5 变为 `5377dbc217e5d3be1b3faa9a6c31afdd`，`world_time` 从 2.674 变为 2.703。
- 定位：逐套单独运行，只有 `mvp02a_persist`（`persistence_test.tscn --uf-persist-mode=full`，无 `--uf-save-slot`）会写默认槽位；`simulation_clock_test`、`navigation_test`、`autonomous_work_test`、`plant_ecology_test` 单独运行时默认存档 MD5 均不变。
- 已从备份恢复，恢复后 MD5 = `c69b5c6ec9db58657652d5895d1f0fb5`，与运行前一致。
- 顺带清理：为 `mvp01_auto` 新建的测试槽位 `saves/mvp01_auto` 已删除，用户存档槽列表回到运行前的 59 个。
- 这是**既有测试卫生问题**（与上一轮记录的 `mvp01_auto` 同类），不是本 PR 引入；建议 `persistence_test` 的 full 模式默认使用独立槽位，或在证据脚本里显式传 `--uf-save-slot`。

## 8. 失败项与复现方法

### F1（阻断，本 PR 目标未达成）D1 暂停面板仍然越界

1. `git checkout f267b00`，Godot 4.7.2 打开 `godot/project.godot`，删除 `.godot` 后重新导入。
2. 图形窗口运行（不要 headless）：主菜单 → Enter Colony。
3. 按 `Esc`。
4. 观察：暂停面板只在左上角露出一小块；`get_global_rect()` = `(-128,-155,256,312)`，按钮中心 y 为负值，鼠标点不到 `继续`。
5. 证据：`postfix_05_pause_menu.png`、`postfix_05b_pause_menu_manual_center.png`（对照）、运行日志中 `pause menu rect=` / `offsets=` 两行。

   D1 连带项：三个确认弹窗在面板越界时同样落在视口外（见 4.1 表格），因此「其它暂停确认弹窗不得越界」这一条也不成立。

### 未发现的新问题

- D2、D3 未复现，判定已修复。
- 本轮没有发现由这 6 个提交新引入的其他解析错误、缺失资源或回归失败。

## 9. 未覆盖 / 限制

- 未在 GitHub Actions 或任何 CI 上执行；仓库当前没有对应 workflow run，结论全部来自本机。
- 未验证导出包（`--export-release`）、多分辨率/缩放、手柄输入、真实音频播放（仓库无音频素材，只能确认总线与控制器初始化）。
- 暂停语义（冻结/Resume/Options/确认弹窗/退出）是在**手工复位面板后**验证的；在已提交代码的原始状态下这些按钮不可达，因此这些通过项不能当作 D1 已修复的证据。
- 未对 `power_grid.gd` 的既有解析错误做任何处理。

## 10. 证据清单（`docs/technical/evidence/template-cleanup/`）

| 文件 | 内容 |
| --- | --- |
| `PR24_POSTFIX_VERIFICATION.md` | 本报告 |
| `postfix_import1.log` / `postfix_import2.log` | 冷导入 / 稳态导入完整控制台日志与退出码 |
| `postfix_gui_run.log` | 图形验证完整控制台（含 `[VERIFY]` 逐条结果） |
| `postfix_gui_report.json` / `postfix_gui_console.log` | 75 条断言的机器可读结果与驱动自身日志 |
| `postfix_01_main_menu.png` … `postfix_12_restart_confirm.png` | 主菜单、五个设置页、Credits、殖民地、暂停（越界/复位对照）、暂停 Options、恢复、确认弹窗、二次进入、退出确认 |
| `postfix_regression/*.stdout.log` / `*.stderr.log` | 15 套回归的原始输出与退出码 |
