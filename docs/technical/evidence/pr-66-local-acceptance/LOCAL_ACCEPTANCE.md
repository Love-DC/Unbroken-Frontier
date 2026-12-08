# PR #66 本地验收记录（Godot 4.7.2 / Windows）

## 当前状态 — 最终测试基线 `fce941593dbb8374bf9643951a0b90c8dab5074c`

**PASS（2026-12-08 最终本地验收）— 此精确基线已在隔离 worktree / 独立 APPDATA 下完成 Godot 4.7.2 实测，四项全部通过。** 详见文末「最终验收：`fce9415...`」章节与 `head-fce9415/VERIFICATION_REPORT.md`。前述 `097053d` 与 `6a296b9` 结果均为历史记录，未被覆盖。

- 代码/测试基线：`fce941593dbb8374bf9643951a0b90c8dab5074c`
- 当前 PR head（文档更新后）：`0040d842b293ff093e646ae82068a6d3ec1c03bb`；它只更新本验收文档，不改变代码/测试基线。
- 其后无新增代码提交；运行时源码、测试驱动和资源均应以此 SHA 为准。
- 新增测试修正：
  - `adab70bba45941efa70b9bfb36384e589e314b11`：测试驱动先通过 `building_record()` 补齐 `building_type`，与正式 HUD 的数据准备路径一致。
  - `fce941593dbb8374bf9643951a0b90c8dab5074c`：增加 `--uf-hud-window=WxH`，并记录/断言实际 screen、window、viewport 尺寸。
- 先前 HEAD `6a296b9` 的真实鼠标选择/移动及 HUD 截图可保留为历史行为证据，但该 HEAD 的自动工作显示断言失败，且 viewport 只有 1028×720，不能替代当前基线验收。

### 当前必须执行

在隔离 worktree 和独立 APPDATA 下，先核对：

```bash
git rev-parse HEAD
git status --short
"$BIN" --version
```

要求 checkout HEAD 精确等于 `fce941593dbb8374bf9643951a0b90c8dab5074c`，工作树无非预期修改。每个 Godot 进程分别记录 stdout、stderr、exit code 和独立 APPDATA。

Headless：

```bash
"$BIN" --headless --path "$PROJ" --import
"$BIN" --headless --path "$PROJ" res://scenes/dev/player_hud_test.tscn
"$BIN" --headless --path "$PROJ" res://scenes/dev/readability_test.tscn
```

正式 GUI：

```bash
mkdir -p "$EV/gui/shots"
"$BIN" --path "$PROJ" --windowed --resolution 1280x720 --position 0,0 \
  res://scenes/dev/player_hud_test.tscn -- \
  --uf-hud-window=1280x720 \
  --uf-hud-shot-prefix="$EV/gui/shots/"
```

### 当前验收判定

1. Import、headless HUD、readability 和 GUI 每项都必须检查真实进程退出码及驱动断言摘要；不能只依据日志中出现的 PASS 文本。
2. GUI 必须记录 `[HUD_WINDOW]` 的 screen/window/viewport 三个值，实际 viewport 必须为 1280×720；不满足则该项不通过。
3. GUI 必须由 viewport 输入事件真实验证左键选择、右键移动、移动中 `Walking` + `Manual move`、移动完成后 `Idle`，以及自动工作移动期间继续显示具体工作名称。
4. 检查以下截图文件均存在且非空：
   - `issue50_selected_before_move.png`
   - `issue50_automatic_work_moving.png`
   - `issue50_manual_moving.png`
   - `issue50_manual_move_idle.png`
5. 本次结果必须绑定精确 HEAD `fce9415...`。若改动运行时代码、测试驱动或资源，更新测试基线并重跑受影响验收；仅更新验收文档/证据不得声称重新测试了代码。
6. 旧 HEAD 的失败记录不得覆盖或删除；最终是否通过以本节新证据和独立复审为准。

**当前结论仍为 PENDING，不是 PASS。PR #66 保持 Draft。**

---



## 历史结果（初始测试 HEAD `097053d`）

**FAIL / 待独立审查**。以下记录只描述初始测试 HEAD `097053d07d44cb2705e662f5ff1ec7b0458a7132`，不代表当前分支最新测试状态。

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

---

# 复验记录：新 HEAD `6a296b9c1b39d8eb4aa80198c66a5cf134a84edc`

本章为追加记录；上方旧 HEAD `097053d...` 的 `get_viewport_rect()` 解析失败、超时 exit=124 和四张截图缺失记录保持不变。

## 精确复验环境

| 项目 | 值 |
| --- | --- |
| 镜像仓库 | `E:/UF-PR-Validation/uf-origin.git`（未使用损坏的 `E:/Unbroken-Frontier`） |
| 分支 | `fix/issue-50-manual-movement-hud-state` |
| fetch 后分支 HEAD | `6a296b9c1b39d8eb4aa80198c66a5cf134a84edc`（与要求一致） |
| 隔离 worktree | `E:/UF-PR-Validation/pr66-r2`（detached） |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 独立 APPDATA | `E:/UF-PR-Validation/pr66-r2-iso/appdata` |
| 本轮证据根目录 | `docs/technical/evidence/pr-66-local-acceptance/head-6a296b9/` |
| GUI 参数 | `--windowed --resolution 1280x720 --position 0,0`，截图前缀 `--uf-hud-shot-prefix=<证据目录>/gui/shots/issue50_` |

用户提交的代码修正 `6a296b9 test: fix viewport lookup in HUD driver` 只把 `player_hud_driver.gd:397` 的 `get_viewport_rect().size` 改为 `get_viewport().get_visible_rect().size`；本轮未改动它或任何其他功能代码。

## 1. 资源导入

- `head-6a296b9/import.exit` = **0**。
- stdout/stderr 完整保留：`head-6a296b9/import.stdout.log`、`import.stderr.log`。
- stderr 仍含 6 条 `BuildingTypes.power_supply/power_demand/is_power_conduit` 解析错误（`power_grid.gd:53-55`）。按用户说明归类为**仓库既有问题**，不是本 PR 引入；本轮未修复。

## 2. Headless 验证

| 场景 | exit | 结构化断言摘要 | 结果 |
| --- | --- | --- | --- |
| `player_hud_test.tscn` | **2** | `[MVP03_HUD_RESULT] ok=false passed=43/44 mode=full` | FAIL |
| `readability_test.tscn` | 0 | `[READ_RESULT] ok=true passed=71 failed=0 exit=0` | PASS |

**原来的解析错误已消失**：headless 与 GUI 的 stderr 中 `get_viewport_rect` 出现次数均为 0；`player_hud_test.tscn` 已跑完 44 项断言并自行退出。

唯一失败断言：

```text
[FAIL] automatic_work_movement_keeps_specific_job { ... "state": "moving to work", "job": "build", "building": "building:1", ... }
```

### 失败分类：测试驱动问题，不是产品 HUD 问题

- `player_hud_driver.gd:274-277` 把 `_work_row(CARRIER)` 的原始字典直接传给 `PlayerTextScript.job_label()`，并要求结果等于 `"Building Wood Wall"`。
- `work_report()`（`colony_exploration.gd:2333` 起）只给出记录 ID `building:1`，没有 `building_type` 字段。
- `player_text.gd:83-95` 明确说明调用方必须解析 `building_type`；缺失时退化为显示记录 ID。
- 真正的 HUD 卡片在 `player_hud.gd:696-699` 通过 `building_record()` 补齐 `building_type` 后再调用 `job_label()`。
- 因此测试驱动拿到的原始行会得到 `"Building building:1"`，失败发生在测试断言的字段准备阶段。GUI 截图 `issue50_automatic_work_moving.png` 中 HUD 实际显示 `Colonist0 - Building Wood Wall`，证明产品显示正确。未修改测试或产品代码，等待独立审查。

## 3. GUI 验证（1280×720 参数）

- `head-6a296b9/gui/player_hud_gui.exit` = **2**，`[MVP03_HUD_RESULT] ok=false passed=56/57 mode=full`。
- 采用真实 GUI 输入：`get_viewport().push_input()` 发送 `InputEventMouseButton`，未直接调用 `command_selected_move()`。
- 关键行为断言：

| 检查 | 结果 | 证据 |
| --- | --- | --- |
| `issue50_real_left_click_selects_colonist` | PASS（`selected=0`） | GUI stdout |
| `issue50_real_right_click_starts_manual_move` | PASS（`state=manual moving`） | GUI stdout |
| `issue50_gui_shows_walking_and_manual_move` | PASS（HUD 含 `Walking`、`Manual move`） | GUI stdout + 截图 |
| `issue50_manual_move_returns_to_idle` | PASS（`reached=true`，`state=idle`，无 `Walking`） | GUI stdout + 截图 |
| `automatic_work_movement_keeps_specific_job` | **FAIL** | 同 headless，测试驱动缺少 `building_type` |

四张指定截图均已生成且非空。由于指定前缀本身以 `issue50_` 结尾、而驱动 tag 也以 `issue50_` 开头，原始文件名为双前缀；随后生成了字节完全一致的指定文件名副本：

| 指定文件名 | 原始文件 | 尺寸 | 字节数 |
| --- | --- | --- | --- |
| `issue50_selected_before_move.png` | `issue50_issue50_selected_before_move.png` | 1028×720 | 201113 |
| `issue50_automatic_work_moving.png` | `issue50_issue50_automatic_work_moving.png` | 1028×720 | 131757 |
| `issue50_manual_moving.png` | `issue50_issue50_manual_moving.png` | 1028×720 | 203938 |
| `issue50_manual_move_idle.png` | `issue50_issue50_manual_move_idle.png` | 1028×720 | 188819 |

**未解决的分辨率差异**：命令使用了 `--resolution 1280x720`，`project.godot:35-36` 也是 `1280x720`，但实际截图 viewport 为 **1028×720**。高度正确、宽度少 252px。未在本次范围内改窗口/渲染设置，记录为待独立审查的环境/窗口尺寸问题。

## 4. 本轮结论

新 HEAD `6a296b9...` 的复验结论为 **FAIL**，原因不是旧的 `get_viewport_rect()` 解析错误（该错误已消失），而是：

1. `automatic_work_movement_keeps_specific_job` 在 headless 与 GUI 均失败；证据显示是测试驱动未补 `building_type`，产品 HUD 文字正确。
2. GUI 实际截图尺寸为 1028×720，与要求的 1280×720 不一致。

真实左键选择、右键移动、移动中 `Walking`/`Manual move`、抵达后 `Idle` 均已由 GUI 断言和截图验证；自动工作名称的**产品显示**由截图确认，但对应测试断言未通过，不标记 PASS。未修改任何功能代码，未改 main，未合并 PR，未覆盖用户正常存档。

---

# 最终验收：代码基线 `fce941593dbb8374bf9643951a0b90c8dab5074c`（2026-12-08）

本章为追加记录；上方 `097053d`、`6a296b9` 的全部历史失败记录保持不变、未被覆盖。

## 精确环境

| 项目 | 值 |
| --- | --- |
| 被测代码/驱动 HEAD | `fce941593dbb8374bf9643951a0b90c8dab5074c` |
| PR 文档 HEAD | `7e447723c340d2ef91557ce14757c77e8f562598`（仅增加验收文档，无源码/驱动/资源变化） |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 镜像仓库 | `E:/UF-PR-Validation/uf-origin.git`（未使用损坏的 `E:/Unbroken-Frontier`） |
| 隔离 worktree | `E:/UF-PR-Validation/pr66-final`（detached，未改正常工作目录） |
| 独立 APPDATA | `E:/UF-PR-Validation/pr66-final-iso/<阶段>/appdata`（每进程独立） |
| 本轮证据目录 | `docs/technical/evidence/pr-66-local-acceptance/head-fce9415/` |

基线 `fce9415` 相对 `6a296b9` 的两处测试修正已核实存在：测试驱动通过 `building_record()` 补齐 `building_type`；新增 `--uf-hud-window=WxH` 并记录/断言实际 screen/window/viewport。

## 结果（退出码 + 结构化断言双重判定）

| 阶段 | exit | 结构化断言摘要 | 结果 |
| --- | ---: | --- | --- |
| 资源导入 | 0 | 导入完成；stderr 含 6 条既有 `BuildingTypes.power_*` 解析错误 | PASS（既有问题） |
| headless `player_hud_test.tscn` | 0 | `[MVP03_HUD_RESULT] ok=true passed=44/44 mode=full` | PASS |
| headless `readability_test.tscn` | 0 | `[READ_RESULT] ok=true passed=71 failed=0 exit=0` | PASS |
| GUI `player_hud_test.tscn` 1280×720 | 0 | `[MVP03_HUD_RESULT] ok=true passed=58/58 mode=full` | PASS |

不以日志 PASS 字样单独判定；GUI stderr 中 `Parse Error` 出现次数为 0，旧 `get_viewport_rect()` 解析错误未再出现。

## GUI 真实 viewport

`[HUD_WINDOW] screen=(1920, 1080) window=(1280, 720) viewport=(1280.0, 720.0) requested=(1280, 720)`

实际 viewport 为 **1280×720**，与要求一致；旧 HEAD 的 1028×720 宽度缺失问题已消除。

## 真实鼠标输入验证

GUI 由 viewport 输入事件发送真实 `InputEventMouseButton` 左键/右键，未直接调用 `command_selected_move()`：

| 检查 | 断言 | 结果 |
| --- | --- | --- |
| 左键选择殖民者 | `issue50_real_left_click_selects_colonist selected=0` | PASS |
| 右键下达移动命令 | `issue50_real_right_click_starts_manual_move state=manual moving` | PASS |
| 移动中 Walking + Manual move | `issue50_gui_shows_walking_and_manual_move` | PASS |
| 抵达后恢复 Idle | `issue50_manual_move_returns_to_idle reached=true state=idle` | PASS |
| 自动工作仍显示具体工作名 | `automatic_work_movement_keeps_specific_job display=Building Wood Wall` | PASS |

## 四张截图核验

全部生成、非空、真实分辨率 1280×720，并已查看关键画面确认内容有效：

| 文件 | 尺寸 | 字节数 | 画面确认 |
| --- | --- | ---: | --- |
| `issue50_selected_before_move.png` | 1280×720 | 202001 | 已生成 |
| `issue50_automatic_work_moving.png` | 1280×720 | 131441 | 已查看：`Colonist0 - Building Wood Wall` |
| `issue50_manual_moving.png` | 1280×720 | 204769 | 已查看：`Colonist0 - Walking` + `Manual move` |
| `issue50_manual_move_idle.png` | 1280×720 | 191973 | 已查看：`Colonist0 - Idle`，无 `Walking` |

## 失败/遗留项分类

- **既有问题（非本次 PR 引入）**：导入 stderr 中 6 条 `BuildingTypes.power_supply()` / `power_demand()` / `is_power_conduit()` 静态函数缺失的解析错误（`power_grid.gd`），此前所有 HEAD 均存在，本轮未修改、不影响四项验收结果。
- 本轮**无代码问题、无测试问题、无环境问题**导致的失败；无需在 PR #66 范围内修改代码。
- 完整报告见 `head-fce9415/VERIFICATION_REPORT.md`；全部 stdout/stderr/exit/manifest 与截图见 `head-fce9415/`。

## 本轮结论

代码基线 `fce9415...` 的四项验收全部 PASS，达到 PR #66 验收标准。未修改 main、未合并 PR、未覆盖用户正常存档、未修改任何功能代码。PR 保持 Draft。
