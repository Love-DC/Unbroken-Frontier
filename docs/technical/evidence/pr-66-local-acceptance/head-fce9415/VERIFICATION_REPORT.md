# PR #66 最终本地验收报告 — 代码基线 `fce941593dbb8374bf9643951a0b90c8dab5074c`

## 结论：分支基线目标行为 PASS；当前 main 集成验收 PENDING

本轮为针对**精确分支代码基线** `fce941593dbb8374bf9643951a0b90c8dab5074c` 的本地 Godot 4.7.2 实测。该结果证明此基线的目标行为通过，但不等于当前 main 集成后的最终验收。PR HEAD `7e447723c340d2ef91557ce14757c77e8f562598` 相对该基线仅增加验收文档 `LOCAL_ACCEPTANCE.md`（63 增 2 删），无源码/测试驱动/资源变化，因此所有运行时结果均绑定基线 `fce9415...`，不以 PR HEAD 或历史 HEAD 的通过结果替代。

## 精确环境

| 项目 | 值 |
| --- | --- |
| PR | #66（Draft，open） |
| 分支 | `fix/issue-50-manual-movement-hud-state` |
| 被测代码/驱动 HEAD | `fce941593dbb8374bf9643951a0b90c8dab5074c` |
| PR 文档 HEAD | `7e447723c340d2ef91557ce14757c77e8f562598`（仅文档） |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 引擎路径 | `D:/工具/Godot_v4.7.2-stable_win64_console.exe` |
| 镜像仓库 | `E:/UF-PR-Validation/uf-origin.git`（未使用损坏的 `E:/Unbroken-Frontier`） |
| 隔离 worktree | `E:/UF-PR-Validation/pr66-final`（detached，未改正常工作目录） |
| 隔离 APPDATA | `E:/UF-PR-Validation/pr66-final-iso/<阶段>/appdata`（每进程独立） |
| 本轮证据目录 | `docs/technical/evidence/pr-66-local-acceptance/head-fce9415/` |

## 基线与修复确认

基线 `fce9415...` 相对旧 HEAD `6a296b9` 包含两处测试修正，均已在本 worktree 核实存在：

- `adab70b`：`player_hud_driver.gd` 在调用 `job_label()` 前通过 `building_record()` 补齐 `building_type`，与正式 HUD 的数据准备路径一致。
- `fce9415`：新增 `--uf-hud-window=WxH`，驱动记录并断言实际 screen/window/viewport。

## 结果明细（退出码 + 结构化断言双重判定）

| 阶段 | exit | 结构化断言摘要 | 结果 |
| --- | ---: | --- | --- |
| 资源导入 | 0 | 导入完成；stderr 含缺失 `.translation` 资源诊断及 `BuildingTypes.power_*` 静态函数解析错误 | PASS（exit=0；诊断未全部溯源） |
| headless `player_hud_test.tscn` | 0 | `[MVP03_HUD_RESULT] ok=true passed=44/44 mode=full` | PASS |
| headless `readability_test.tscn` | 0 | `[READ_RESULT] ok=true passed=71 failed=0 exit=0` | PASS |
| GUI `player_hud_test.tscn` 1280×720 | 0 | `[MVP03_HUD_RESULT] ok=true passed=58/58 mode=full` | PASS |

所有阶段均同时核对真实进程退出码与驱动结构化断言摘要，不以日志中的 PASS 字样单独判定；GUI stderr 中 `Parse Error` 出现次数为 0，旧 `get_viewport_rect()` 解析错误未再出现。注意：导入 stderr 还含 Maaacks 模板及项目语言目录下若干 `.translation` 编译资源无法打开的诊断；本轮未确认其来源。headless HUD、readability 与 GUI stderr 均含 Beehave capture 未注册、ObjectDB 实例泄漏及资源仍在使用的退出期诊断。相关进程 exit=0，结构化断言通过，但不能据此称 stderr clean。

## GUI 真实 viewport

`[HUD_WINDOW] screen=(1920, 1080) window=(1280, 720) viewport=(1280.0, 720.0) requested=(1280, 720)`

实际 viewport 为 **1280×720**，与要求一致；旧 HEAD 的 1028×720 宽度缺失问题已消除。

## 真实鼠标输入验证

GUI 由 viewport 输入事件发送真实 `InputEventMouseButton` 左键/右键（非直接调用 `command_selected_move()`）。关键断言全部 PASS：

| 检查 | 断言 | 结果 |
| --- | --- | --- |
| 左键选择殖民者 | `issue50_real_left_click_selects_colonist selected=0` | PASS |
| 右键下达移动命令 | `issue50_real_right_click_starts_manual_move state=manual moving` | PASS |
| 移动中 Walking + Manual move | `issue50_gui_shows_walking_and_manual_move`（HUD 含 `Walking`、`Manual move`） | PASS |
| 抵达后恢复 Idle | `issue50_manual_move_returns_to_idle reached=true state=idle`（无 `Walking`） | PASS |
| 自动工作移动仍显示具体工作名 | `automatic_work_movement_keeps_specific_job display=Building Wood Wall` | PASS |

## 四张截图核验

全部生成、非空、真实分辨率 1280×720（非启动参数推断），且已查看关键画面确认内容有效：

| 文件 | 尺寸 | 字节数 | 画面确认 |
| --- | --- | ---: | --- |
| `issue50_selected_before_move.png` | 1280×720 | 202001 | 已生成 |
| `issue50_automatic_work_moving.png` | 1280×720 | 131441 | 已查看：`Colonist0 - Building Wood Wall` |
| `issue50_manual_moving.png` | 1280×720 | 204769 | 已查看：`Colonist0 - Walking` + `Manual move` |
| `issue50_manual_move_idle.png` | 1280×720 | 191973 | 已查看：`Colonist0 - Idle`，无 `Walking` |

## 失败/遗留项分类

- **已知既有问题**：导入 stderr 中 `power_grid.gd` 对 `BuildingTypes.power_supply()` / `power_demand()` / `is_power_conduit()` 的静态函数解析错误，历史 HEAD 已存在。
- **未溯源的导入诊断**：Maaacks 模板与项目语言目录下若干 `.translation` 编译资源无法打开；导入 exit=0，但本轮未确认是否由首次导入/资源生成时序造成。
- **退出期诊断**：headless HUD、readability、GUI stderr 均报告 `Capture not registered: 'beehave'`、ObjectDB 实例泄漏和资源仍在使用。目标断言及进程退出码通过，但清理诊断未解决。
- 本轮**无代码问题、无测试问题、无环境问题**导致的失败；无需在 PR #66 范围内修改代码。
- 旧 HEAD `097053d`（解析失败/超时）、`6a296b9`（`building_type` 断言失败、1028×720）的记录均已保留在 `LOCAL_ACCEPTANCE.md` 历史章节，未被覆盖。

## 与当前 main 的集成状态

当前 PR HEAD（2026-12-08）相对 base `main @ 7243441cbaa468eccc117b6fe5b3b012566a7451` 的 GitHub compare 状态为 diverged：PR 分支 ahead 19 / behind 42，merge base 为 `b9e5024c12745b58ea007113735a05c46257d387`。因此本报告的测试基线 `fce9415...` 尚未包含当前 main 的全部后续提交。必须先将最新 main 合入 PR 分支，在新的合并 HEAD 上重跑 import、headless HUD、readability 与 GUI 1280×720 验收；本报告保留为有效的历史分支基线证据，不得当作合并后验收。

## 边界声明

- 未修改 main，未合并 PR，PR 仍为 Draft/open。
- 未覆盖正常工作目录或用户正常存档；所有 Godot 进程使用隔离 APPDATA，路径记录在各自 manifest。
- 未修改任何功能代码、测试驱动或产品设计；本轮仅验证与诊断。
- 全部结果来自本地 Godot 4.7.2 实测，不是 mock；未测试项一律不标 PASS。
