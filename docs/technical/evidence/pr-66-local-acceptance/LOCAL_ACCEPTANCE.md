# PR #66 本地验收记录（Godot 4.7.2 / Windows）

## 结论

**FAIL / 待独立审查**。不得以本次结果合并 PR #66，也未修改 main 或任何功能代码。

- Headless `readability_test.tscn`：PASS（71/71，exit=0）。
- Headless `player_hud_test.tscn`：FAIL（有界超时 exit=124），驱动脚本 GDScript 解析错误，未产生断言摘要。
- GUI 1280×720 正式殖民地场景测试驱动：FAIL（有界超时 exit=124），同一解析错误；四张指定截图均未生成。
- 失败分类：**代码问题（PR 分支测试驱动）**，非 mock、非环境问题。未自行修复。

## 精确环境

| 项目 | 值 |
| --- | --- |
| PR | #66（Draft，open） |
| 分支 | `fix/issue-50-manual-movement-hud-state` |
| 测试 HEAD | `097053d07d44cb2705e662f5ff1ec7b0458a7132` |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 引擎路径 | `D:/工具/Godot_v4.7.2-stable_win64_console.exe` |
| 镜像仓库 | `E:/UF-PR-Validation/uf-origin.git` |
| 隔离 worktree | `E:/UF-PR-Validation/pr66`（detached，未改正常工作目录） |
| 隔离 APPDATA | `E:/UF-PR-Validation/pr66-iso/appdata` |
| GUI 分辨率 | 1280×720（`--windowed --resolution 1280x720 --position 0,0`） |

## 执行命令

```bash
BIN='D:/工具/Godot_v4.7.2-stable_win64_console.exe'
PROJ=E:/UF-PR-Validation/pr66/godot
EV=E:/UF-PR-Validation/pr66/docs/technical/evidence/pr-66-local-acceptance
APPDATA=E:/UF-PR-Validation/pr66-iso/appdata

"$BIN" --headless --path "$PROJ" --import
"$BIN" --headless --path "$PROJ" res://scenes/dev/player_hud_test.tscn
"$BIN" --headless --path "$PROJ" res://scenes/dev/readability_test.tscn

"$BIN" --path "$PROJ" --windowed --resolution 1280x720 --position 0,0 \
  res://scenes/dev/player_hud_test.tscn -- \
  --uf-hud-shot-prefix="$EV/gui/shots/issue50_"
```

`player_hud_test.tscn` 即本题所要求的正式殖民地场景测试驱动：根场景使用 `colony_exploration.gd` 控制器，加载并检查 `res://scenes/game/colony_world.tscn`，并在 GUI 模式下通过 `get_viewport().push_input()` 发送真实 `InputEventMouseButton` 左键/右键事件，而不是直接调用 `command_selected_move()`。

## 结果明细

| 阶段 | 退出码 | 断言摘要 | 结果 |
| --- | --- | --- | --- |
| 资源导入 | 0（`import.exit`） | 见 `import.stdout.log` / `import.stderr.log` | PASS（但 stderr 含 6 条 `BuildingTypes.power_supply/power_demand/is_power_conduit` 解析错误，待独立审查） |
| headless player_hud_test | 124（`headless/player_hud_test.timeout.exit`） | 无；驱动脚本未加载 | FAIL |
| headless readability_test | 0（`headless/readability_test.exit`） | `[READ_RESULT] ok=true passed=71 failed=0 exit=0` | PASS |
| GUI player_hud_test | 124（`gui/player_hud_gui.exit`） | 无；驱动脚本未加载 | FAIL |

### 阻断性错误

`headless/player_hud_test.timeout.stderr.log` 与 `gui/player_hud_gui.stderr.log` 均包含：

```text
SCRIPT ERROR: Parse Error: Function "get_viewport_rect()" not found in base self.
   at: GDScript::reload (res://scripts/dev/player_hud_driver.gd:397)
ERROR: Failed to load script "res://scripts/dev/player_hud_driver.gd" with error "Parse error".
```

精确 HEAD 中 `godot/scripts/dev/player_hud_driver.gd` 第 397 行为：

```gdscript
var viewport_size: Vector2 = get_viewport_rect().size
```

该驱动 `extends Node`；`get_viewport_rect()` 不是 `Node` 的方法，因此脚本在加载阶段解析失败。该行由本 PR 分支提交 `4338bd1 Test movement status through player input` 引入。进程停在启动后的 `[vortarisecs] world created`，不进入断言阶段，故用 180s（headless）/240s（GUI）有界超时终止并记录 exit=124。未修改该行。

### 未完成的 GUI 验收项

因驱动脚本未加载，以下检查均未执行，不能标记 PASS：

1. 实际左键选择殖民者；
2. 实际右键下达移动命令；
3. 移动中显示 `Walking` + `Manual move`；
4. 抵达后恢复 `Idle`；
5. 自动工作中的殖民者仍显示正确工作名称（如 `Building Wood Wall`）。

四张指定截图应保存于 `gui/shots/`，但目录为空：

- `issue50_selected_before_move.png`
- `issue50_automatic_work_moving.png`
- `issue50_manual_moving.png`
- `issue50_manual_move_idle.png`

## 失败分类与未解决问题

- **代码问题**：PR 分支内 `player_hud_driver.gd` 使用了当前基类不支持的 API，导致测试驱动无法加载。不是环境差异（同机同引擎下 readability 测试通过），也不是 mock 测试。
- 附加待审项：导入阶段的 `power_grid.gd` 解析错误同样出现在该 HEAD；本次未修改。
- 需由独立审查决定正确修复方式（例如使用 `get_viewport().get_rect()` 或调整脚本基类）后，再在相同精确 HEAD 或更新后的 HEAD 上重跑本套验收。当前验收结论保持 **FAIL**。

## 证据文件

- `environment.txt`：精确 HEAD 与 Godot 版本。
- `import.stdout.log`、`import.stderr.log`、`import.exit`。
- `headless/player_hud_test.stdout.log`、`headless/player_hud_test.stderr.log`、`headless/player_hud_test.exit`（首次未界定时被终止，无 exit 文件）、`headless/player_hud_test.timeout.*`。
- `headless/readability_test.stdout.log`、`headless/readability_test.stderr.log`、`headless/readability_test.exit`。
- `gui/player_hud_gui.stdout.log`、`gui/player_hud_gui.stderr.log`、`gui/player_hud_gui.exit`、`gui/shots/`。

## 边界声明

- 未合并任何 PR，未修改 main，未修改功能代码，未覆盖用户正常存档。
- 所有 Godot 进程均使用隔离 APPDATA；`user://` 与存档槽位均落在 `E:/UF-PR-Validation/pr66-iso/` 下。
- 本报告全部结果来自本地 Godot 实测，不是 mock；未测试的项一律标为未验证。
