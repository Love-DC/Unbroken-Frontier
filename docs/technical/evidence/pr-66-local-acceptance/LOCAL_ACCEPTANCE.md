## 当前状态 — main 集成后最终验收 PASS（2026-12-08）

**两阶段验收均 PASS，且明确区分：**（1）旧分支代码基线 `fce941593dbb8374bf9643951a0b90c8dab5074c` 的历史 PASS（见下方「最终验收：`fce9415...`」章节与 `head-fce9415/`，保留不改）；（2）**本次将最新 `origin/main`（`7243441...`）以 merge 合入 PR 分支后，在最终测试 HEAD `2f78aefa31b50cd522310ea6d7162bdb6990ff51` 上重新完成的 Godot 4.7.2 验收（见文末「main 集成后验收」章节与 `head-2f78aef/`）**。Import、headless HUD、readability、GUI HUD 四项在集成 HEAD 上均通过；GUI 实际 viewport 1280×720，真实鼠标输入/状态/四张截图均已核验。旧基线的 PASS 不被冒充为集成后结果。

- 合入的 main：`7243441cbaa468eccc117b6fe5b3b012566a7451`（fetch 后核对）。
- merge 前 PR HEAD：`16a372013e88ab3ffe7fb1128142e27aa4946dc9`；merge base `b9e5024c`；无冲突。
- merge commit / 最终测试 HEAD：`2f78aefa31b50cd522310ea6d7162bdb6990ff51`（双亲 16a3720 + 7243441）。
- 历史基线验收（旧）：`head-fce9415/VERIFICATION_REPORT.md`（fce9415，保留）。
- 本次集成验收（新）：`head-2f78aef/VERIFICATION_REPORT.md`（2f78aef）。
- PR 旧基线验收记录：https://github.com/Love-DC/Unbroken-Frontier/pull/66#issuecomment-7511451693
- PR #66 仍为 Open / Draft；未合并，未修改 main，未覆盖用户正常存档。

### 验收结果

| 阶段 | exit | 结构化断言摘要 | 结果 |
| --- | ---: | --- | --- |
| 资源导入 | 0 | 导入完成；stderr 另含缺失 `.translation` 资源诊断及既有 `power_grid.gd` 静态函数解析错误 | PASS（非零退出；诊断已记录，来源未全部确认） |
| headless `player_hud_test.tscn` | 0 | `ok=true passed=44/44` | PASS |
| headless `readability_test.tscn` | 0 | `ok=true passed=71 failed=0` | PASS |
| GUI `player_hud_test.tscn` | 0 | `ok=true passed=58/58` | PASS |

GUI 实测 viewport：1280×720。左键选择、右键移动、移动中 `Walking` + `Manual move`、抵达后 `Idle`、自动工作显示 `Building Wood Wall` 均通过。四张指定截图均为非空 1280×720，并已核验关键画面。此结果绑定 `fce9415`，不是当前 main 集成后的结果。

**stderr 诊断（非阻断，但未清零）：** 导入日志除重复出现的 3 类 `BuildingTypes.power_*` 静态函数解析错误外，还报告 Maaacks 模板及项目语言目录下若干 `.translation` 编译资源无法打开；其来源/是否仅为首次导入时序问题未在本轮确认。两个 headless suite 与 GUI suite 的 stderr 还报告 Beehave capture 未注册、ObjectDB 实例泄漏及资源仍在使用。对应进程均 exit=0，结构化断言分别为 44/44、71/71、58/58，目标 GUI 行为和截图均通过；这些引擎/插件清理与导入诊断应作为独立工程问题跟踪，不应描述为“stderr clean”。本轮未扩大修复范围。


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

---

# main 集成后验收：merge commit `2f78aefa31b50cd522310ea6d7162bdb6990ff51`（2026-12-08）

本章为追加记录；上方 `097053d`、`6a296b9`、`fce9415` 的所有历史记录（含失败与 PASS）均保留、未覆盖。

## 集成信息

| 项目 | 值 |
| --- | --- |
| 合入的 main | `7243441cbaa468eccc117b6fe5b3b012566a7451`（fetch 后核对，未假定停留） |
| merge 前 PR HEAD | `16a372013e88ab3ffe7fb1128142e27aa4946dc9` |
| merge commit / 测试 HEAD | `2f78aefa31b50cd522310ea6d7162bdb6990ff51`（双亲 16a3720 + 7243441） |
| merge base | `b9e5024c12745b58ea007113735a05c46257d387` |
| 冲突 | 无（PR 与 main 改动文件无重叠，git merge 自动完成） |
| 方式 | `git merge --no-ff`（未 rebase、未 force-push） |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 隔离 worktree / APPDATA | `E:/UF-PR-Validation/pr66-merge` / `E:/UF-PR-Validation/pr66-merge-iso/<阶段>/appdata` |

合并后核实 #50 关键行为保留：`player_text.gd:115/138` 的 `moving`/`manual moving → Walking`、`:146/170` 的 `colonist_detail → Manual move`、自动工作具体工作名（`building_record()` 补 `building_type`）、`--uf-hud-window` 断言；main 其他 HUD/UX/游戏逻辑均保留。

## 结果（退出码 + 结构化断言双重判定）

| 阶段 | exit | 结构化断言摘要 | 结果 |
| --- | ---: | --- | --- |
| 资源导入 | 0 | 导入完成；stderr 非空（见下） | PASS（诊断非阻断） |
| headless `player_hud_test.tscn` | 0 | `[MVP03_HUD_RESULT] ok=true passed=44/44 mode=full` | PASS |
| headless `readability_test.tscn` | 0 | `[READ_RESULT] ok=true passed=71 failed=0 exit=0` | PASS |
| GUI `player_hud_test.tscn` 1280×720 | 0 | `[MVP03_HUD_RESULT] ok=true passed=58/58 mode=full` | PASS |

## GUI 真实 viewport 与真实鼠标输入

`[HUD_WINDOW] screen=(1920,1080) window=(1280,720) viewport=(1280.0,720.0) requested=(1280,720)` — 实测 1280×720。

左键选择（`selected=0`）、右键移动（`state=manual moving`）、移动中 `Walking` + `Manual move`、抵达后 `Idle`、`automatic_work_movement_keeps_specific_job display=Building Wood Wall` 全部 PASS，由真实 viewport 鼠标事件驱动。

## 四张截图

`issue50_selected_before_move.png`（201987 B）、`issue50_automatic_work_moving.png`（131238 B）、`issue50_manual_moving.png`（204980 B）、`issue50_manual_move_idle.png`（191937 B）均存在、非空、1280×720；关键画面已查看并与断言一致。完整证据见 `head-2f78aef/`。

## stderr 遗留诊断（非干净，如实记录）

- import stderr（128 行）：`menus_translations.{en,fr,zh_CN,zh_TW}.translation` 与 `unbroken_frontier.{en,zh_CN,zh_TW,fr}.translation` 资源加载失败；`power_grid.gd:53-55` 三条既有 `BuildingTypes.power_*` 解析错误；末尾 `Canceling suspended execution of "_check_all_registered_plugins" due to a script reload`。
- headless/GUI stderr（各 6 行）：`Capture not registered: 'beehave'`、`ObjectDB instances leaked at exit`、`resources still in use at exit` 退出期诊断。
- 以上均为历史遗留/插件与退出期问题，不影响四项 exit=0 与断言 PASS。

## 结论

最新 `origin/main` 已以 merge 合入 PR #66 分支，无冲突；合并后精确 HEAD `2f78aef...` 的四项验收全部 PASS，达到最终验收标准。完整报告见 `head-2f78aef/VERIFICATION_REPORT.md`。未修改 main、未合并 PR、PR 保持 Draft、未覆盖正常存档、未删除旧证据。
