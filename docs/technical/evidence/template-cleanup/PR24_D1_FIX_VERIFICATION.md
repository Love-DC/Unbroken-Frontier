# PR #24 D1 暂停菜单修复后验证

**验证日期：** 2026-12-03
**Godot：** `4.7.2.stable.official.ed1daf0bf`（`Engine.get_version_info()` 报 `4.7.2-stable (official)`）
**操作系统：** Windows `10.0.26300`（`OS.get_version()`），窗口 1280×720
**分支：** `chore/remove-template-shell`
**被测代码 HEAD：** `98537f6`（修复提交）在 `e446dd2` 之上，只改 `godot/scenes/windows/pause_menu.gd`
**验证方式：** 本机真实图形窗口实跑 + 真实鼠标/键盘事件；无头回归 15 套
**CI：** 本 PR 没有对应 GitHub Actions workflow run。以下全部是本地结果，**不是 CI 通过**。

---

## 1. 结论

**D1 已修复并通过复验。** 冷启动 → 主菜单 → 进入殖民地 → `Esc` 的真实路径下，暂停面板稳定渲染在 `(512, 204) 256×312`，中心 `(640, 360)`，完整落在 1280×720 视口内；五个按钮与三个确认弹窗全部居中可点；暂停期间世界时间、殖民者位置、迷雾计数冻结；`Resume` 真实鼠标点击后恢复推进；返回主菜单并二次进入殖民地后表现一致；额外 5 次开合循环、以及 12 次「取消确认弹窗后点 Resume」全部通过。15 套回归 15/15 `exit=0`，819 条断言全通过，真实用户存档未被触碰。

| 项目 | 结果 |
| --- | --- |
| D1 暂停面板位置/居中 | 通过（100/100 条 GUI 断言） |
| 五个暂停按钮真实鼠标点击 | 通过 |
| Restart / Main Menu / Exit 确认弹窗 | 通过（居中、完整、可点、可取消） |
| 暂停冻结 / Resume 恢复 | 通过（真实模拟状态采样） |
| 返回主菜单 + 二次进入殖民地 | 通过 |
| 15 套回归 | 15/15 exit=0，819 断言，0 失败 |
| 用户数据安全 | 通过（隔离环境；真实存档 87 个文件指纹不变） |

---

## 2. 根因与修复

### 2.1 根因（修复前实测）

`PauseMenu._popup_open_coroutine()` 在 `await super._popup_open_coroutine()` 返回后立即居中。基类
`PopupWindowPanel._popup_open_coroutine()` 的 `_setup_parent_instance_coroutine()` 走到
`_reparent_coroutine()` 时，是先 `reparent.call_deferred(_parent_instance)` 再 `await tree_entered`；
`tree_entered` 触发时节点虽然已挂到 CanvasLayer 下，但 Control 布局仍持有重挂载前的矩形。此刻调用
`set_anchors_and_offsets_preset(PRESET_CENTER)`，偏移按旧的 `ColonyWorld`（Node2D，0×0）矩形求解，
再按 CanvasLayer 的 0.5 锚点折算，两者等价于「目标位置 − 0.5×视口」：

```
修复前：rect = (-128.0, -155.0) 256×312   offsets = (-768.0, -515.0, -512.0, -203.0)
        -768 = -128 - 640,  -515 = -155 - 360     ← 正是减掉了半个视口
```

面板停在左上角，只有一小块可见，`继续 / 重新开始 / 选项 / 主菜单 / 退出游戏` 全部在屏幕外，
三个确认弹窗（父级是同一块错位区域）也一起越界。

### 2.2 修复

只改项目侧 `godot/scenes/windows/pause_menu.gd`，等父类流程结束后**再多等一帧**让布局稳定，然后重新应用居中预设：

```gdscript
func _popup_open_coroutine() -> void:
	await super._popup_open_coroutine()
	await get_tree().process_frame
	if is_inside_tree():
		set_anchors_and_offsets_preset(Control.PRESET_CENTER)
```

未修改 `addons/` 任何文件，未改场景文件，未改暂停菜单功能，未引入新抽象。

### 2.3 修复后实测

```
rect = (512.0, 204.0) 256×312  中心 (640.0, 360.0)  inside=true centered=true
parent = /root/ColonyWorld/PauseMenuPopupParent (CanvasLayer)
anchors = (0.50, 0.50, 0.50, 0.50)   offsets = (-80.0, -142.0, 80.0, 142.0)
```

---

## 3. 验证方法

- 真实图形窗口（`--path .`，非 headless），1280×720，与 `project.godot` 的 `display/window/size` 一致。
- 输入全部走 `Viewport.push_input()` 投递的**真实事件**：`InputEventMouseMotion` + `InputEventMouseButton`（左键按下/抬起）、`InputEventKey`（Esc 按下/抬起），不是 `emit_signal("pressed")`。
- 驱动为临时 Autoload（`res://verify_tmp/`），验证后已删除，`project.godot` 已还原（`git diff` 为空）。
- **驱动从不调用居中 API、从不写节点坐标或偏移**；报告里的每个矩形都是代码实际产生的布局结果。
- 本文件中的「通过」只代表本机实跑通过。

---

## 4. 界面与暂停逐项结果

`d1fix_gui_report.json`：**100 条断言，100 通过，0 失败**；`d1fix_gui_run.log` 中 `FAIL` 计数为 0。

### 4.1 冷启动与主菜单

| 检查 | 结果 |
| --- | --- |
| 冷启动直接进入 `MainMenu` | 通过 |
| 四个按钮存在（Enter Colony / Options / Credits / Exit） | 通过 |
| 真实点击 `Enter Colony` 进入 `ColonyWorld` | 通过（按钮 rect `(576,338) 128×31`） |

### 4.2 暂停面板（真实 `Esc` 路径，未做任何人工复位）

| 检查 | 实测 | 结果 |
| --- | --- | --- |
| `Esc` 打开暂停菜单 | `PauseMenu` 可见 | 通过 |
| 暂停生效 | `get_tree().paused = true` | 通过 |
| 面板完整位于视口内 | `(512,204) 256×312` | 通过 |
| 面板居中 | 中心 `(640,360)`，偏差 0 px（阈值 2 px） | 通过 |

五个按钮的屏幕矩形（均为 224×31，x=528）：

| 按钮 | 文字 | rect | 完整可见 |
| --- | --- | --- | --- |
| CloseButton | 继续 | `(528, 267)` | 是 |
| RestartButton | 重新开始 | `(528, 314)` | 是 |
| OptionsButton | 选项 | `(528, 361)` | 是 |
| MainMenuButton | 主菜单 | `(528, 408)` | 是 |
| ExitButton | 退出游戏 | `(528, 455)` | 是 |

五个按钮**全部用真实鼠标点击**（不是 Esc 代替 Resume）。

### 4.3 三个确认弹窗

| 弹窗 | rect | 中心 | 内部按钮点击 |
| --- | --- | --- | --- |
| Restart Confirmation | `(560, 298) 160×123` | `(640, 359.5)` | 取消 / Confirm 可点 |
| Main Menu Confirmation | `(530, 298) 220×123` | `(640, 359.5)` | 取消 / Confirm 可点 |
| Exit Confirmation | `(560, 298) 160×123` | `(640, 359.5)` | 取消 / Confirm 可点 |

三者均 `inside=true`、`centered=true`，左上角越界问题消失。取消后暂停菜单保持打开且仍冻结
（`cancelling keeps the pause menu open` / `cancelling exit keeps the pause menu open` 均通过）。

### 4.4 暂停真的冻结模拟（采样真实状态）

```
paused  world_time 1.501 -> 1.501   colonist (24.0, 24.0) -> (24.0, 24.0)
        explored 314 -> 314         revealed 314 -> 314
```

`world_time`、殖民者位置、迷雾探索/揭示计数在 1.2 s 内全部不动。暂停中打开 Options 再关闭，仍然暂停，
`world_time` 仍冻结。

### 4.5 Resume 与恢复

```
点击 Resume → get_tree().paused = false，PauseMenu 隐藏
resumed world_time 2.132 -> 3.135
move order    colonist (24.0, 24.0) -> (100.9, 24.0)
```

### 4.6 场景往返与二次进入

- 暂停 → `主菜单` → `Confirm`：回到 `MainMenu`，树未暂停，未残留 `PauseMenu`。
- 再次 `Enter Colony`：`ColonyWorld` 正常，`Esc` 后暂停面板仍为 `(512, 204) 256×312`、居中，
  五个按钮全部在屏幕上，Restart 确认弹窗同样居中；二次冻结采样 `world_time` 不变；二次 Resume 后
  `world_time` 继续推进。
- 额外的 **5 次开合循环**：每次面板都在 `(512,204)` 居中，每次 Resume 都恢复。

### 4.7 「取消确认弹窗 → Resume」专项压测

首轮验证中有一次观察到二次进入后 Resume 未生效（见 §7），因此单独写了一个压测驱动重复该组合：

`d1fix_stress_report.json`：**41 条断言全通过**，两次独立运行均 `41/41`。覆盖 2 次进入殖民地 × 每次 3 轮
「Esc → Restart → 取消 → Resume」，即 **12 次取消后 Resume 全部恢复**，并逐次校验面板居中、`world_time` 推进。

---

## 5. 工程导入

`d1fix_import.log`（删除 `.godot` 后 `--headless --editor --quit`，隔离用户数据）：`exit=0`。

- `pause_menu.gd` 无 Parse Error / SCRIPT ERROR。
- `Resource file not found` = 0；Missing Script / Missing Resource / Autoload 初始化错误 = 0。
- 唯一错误仍是**既有问题** `power_grid.gd`：

```
SCRIPT ERROR: Parse Error: Static function "power_supply()" not found in base "BuildingTypes".
SCRIPT ERROR: Parse Error: Static function "power_demand()" not found in base "BuildingTypes".
SCRIPT ERROR: Parse Error: Static function "is_power_conduit()" not found in base "BuildingTypes".
ERROR: Failed to load script "res://scripts/world/power_grid.gd" with error "Parse error".
```

该文件依赖尚未合并的 `feat/mvp-02c-b-power-grid` 中的 `BuildingTypes` 方法，非本 PR 引入，本轮按要求不处理、不扩大范围。

---

## 6. 15 套自动化回归

在**隔离的临时 Godot 用户数据环境**运行（`APPDATA=<临时目录>`，Godot 的 `user://` 随之落到
`…/app_userdata/Unbroken Frontier`，与真实存档目录完全分离）。原始 stdout/stderr 见
`d1fix_regression/`。

| # | 套件 | 结果行 | 断言 | exit |
| --- | --- | --- | --- | --- |
| 1 | eco_full | `[ECO_RESULT] total=116 failed=0 ok=true` | 116 | 0 |
| 2 | eco_legacy | `[ECO_LEGACY] total=12 failed=0 ok=true` | 12 | 0 |
| 3 | eco_broken | `[ECO_BROKEN] total=8 failed=0 ok=true` | 8 | 0 |
| 4 | eco_shot | `[ECO_SHOT] total=7 failed=0 ok=true` | 7 | 0 |
| 5 | sd01_full | `[WORK_RESULT] ok=true passed=75/75 mode=full` | 75 | 0 |
| 6 | sd01_verify | `[WORK_RESULT] ok=true passed=5/5 mode=verify` | 5 | 0 |
| 7 | sd01_broken | `[WORK_RESULT] ok=true passed=4/4 mode=broken` | 4 | 0 |
| 8 | sd01_dup | `[WORK_RESULT] ok=true passed=2/2 mode=dup` | 2 | 0 |
| 9 | sd01_shot | `[WORK_RESULT] ok=true passed=7/7 mode=shot` | 7 | 0 |
| 10 | mvp01_auto | `[MVP01_RESULT] ok=true checks=31` | 31 | 0 |
| 11 | clock_full | `[CLOCK_RESULT] ok=true passed=27/27 mode=full` | 27 | 0 |
| 12 | nav_full | `[NAV_RESULT] ok=true passed=31/31 mode=full` | 31 | 0 |
| 13 | mvp02a_persist | `[MVP02A_PERSISTENCE_RESULT] ok=true passed=178/178 mode=full` | 178 | 0 |
| 14 | mvp02b_ore | `[MVP02B_ORE_RESULT] ok=true passed=150/150 mode=full` | 150 | 0 |
| 15 | mvp02c_a | `[MVP02C_A_RESULT] ok=true passed=166/166 mode=full` | 166 | 0 |

**合计 15/15 exit=0，819 条断言，0 失败。** 15 份 stderr 中 `SCRIPT ERROR` / `Parse Error` 计数均为 0。
断言、参数、预期值均未修改，未跳过任何用例。

---

## 7. 数据安全

- 回归与 GUI 全程使用隔离用户数据目录，`persistence_test --uf-persist-mode=full`（已知会覆盖
  `user://saves/default`）只写进了临时目录，**没有触碰真实用户存档**；未修改持久化系统。
- 真实用户数据前后指纹完全一致：

```
真实目录：%APPDATA%/Godot/app_userdata/Unbroken Frontier
文件数 87，逐文件 md5 清单：
  before = d7bf3c44f789f144bcb18efa571ebda7
  after  = d7bf3c44f789f144bcb18efa571ebda7   （逐行内容完全相同）
saves/default/world.json md5 = c69b5c6ec9db58657652d5895d1f0fb5（前后一致）
```

- 本次未备份/恢复操作，因为从未写入真实目录；验证前的备份快照仍保留在 `E:/UF-verify-backup/`（仓库外）。

## 8. 未解释的观察（如实记录）

主驱动**首跑**时，二次进入殖民地后的 `Resume` 有一次未恢复（`78/80`，2 条断言失败），当时该版本驱动
还没有后续加入的诊断与循环压测。随后同一份代码连续 4 次运行均为 `100/100`，再加上 §4.7 的两次专项压测
（各 12 次「取消后 Resume」）全部通过。**首跑日志被后续运行覆盖，未保留原始证据**，因此无法确认是驱动侧
输入时序（首跑时脚本/着色器编译造成的帧停顿）还是产品侧一次瞬时状态问题。

建议独立审查时留意 `PauseMenuController.pause()` → `WindowPanel.open()` → `close()` 这条链上
`_initial_pause_state` 的取值时机；本轮未修改该逻辑，也不认为它属于 D1 修复范围。

## 9. 尚未覆盖

- 导出包（export template 构建）未验证，仅验证编辑器内实跑。
- 多分辨率 / 窗口缩放 / DPI 缩放未验证，只验证 1280×720。
- 手柄输入、真实音频播放（仓库无音频素材）未验证。
- 本次只验证 D1 修复，未复查上一轮已确认的 D2/D3 行为（结论见 `PR24_POSTFIX_VERIFICATION.md`）。

## 10. 证据清单（本目录）

| 文件 | 内容 |
| --- | --- |
| `PR24_D1_FIX_VERIFICATION.md` | 本报告 |
| `d1fix_import.log` | 冷导入完整控制台日志 + 退出码 |
| `d1fix_gui_run.log` | 主验证实跑完整控制台（100 条断言） |
| `d1fix_gui_repeat1.log` / `d1fix_gui_repeat2.log` | 同版本重跑，各 100/100 |
| `d1fix_gui_report.json` | 主验证机器可读报告（逐条断言 + 矩形） |
| `d1fix_gui_console.log` | 主验证逐条 `[VERIFY]` 文本 |
| `d1fix_01_main_menu.png` … `d1fix_10_pause_second_entry.png` | GUI 截图（主菜单、殖民地、居中暂停面板、三个确认弹窗、暂停内 Options、Resume 后、二次进入） |
| `d1fix_stress_run1.log` / `d1fix_stress_run2.log` | 取消后 Resume 专项压测日志（各 41/41） |
| `d1fix_stress_report.json` | 压测机器可读报告 |
| `d1fix_regression/` | 15 套回归原始 stdout / stderr（含 exit 行） |
