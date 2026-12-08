# UX-02 本地验收最终报告（PR #71 / PR #73）

日期：2026-12-08。以下结果均来自实际执行；未运行的测试没有写为 PASS。

## 1. 版本与基线

- Godot 精确版本：`4.7.2.stable.official.ed1daf0bf`
- 引擎：`D:/工具/Godot_v4.7.2-stable_win64_console.exe`
- 远程 SHA 在执行前重新核对：`main=7243441cbaa468eccc117b6fe5b3b012566a7451`、PR #71=`c5eef201f5423ccd789e0aad30a07f1cc7ded358`、PR #73=`9e5974b8d9833fbbf346851d816f9412800fabc8`。
- 所有工作均在独立 worktree 完成：`E:/UF-PR-Validation/pr71-ux02`、`E:/UF-PR-Validation/pr73-ux02`；日常工作目录 `E:/Unbroken-Frontier` 未改动。
- 每个 Godot 进程使用独立 APPDATA（`pr71-ux02-iso/<suite>/appdata`、`pr73-ux02-iso/<suite>/appdata`），未触及用户日常存档。

## 2. 分支集成（no-ff，无 rebase / force-push / 删除提交）

| PR | 集成提交 | 父提交 1 | 父提交 2 |
| --- | --- | --- | --- |
| #71 | `57394af6eb43870935b5751c31c22078334a42bb` | `c5eef201f5423ccd789e0aad30a07f1cc7ded358` | `7243441cbaa468eccc117b6fe5b3b012566a7451` |
| #73 | `b2b56abec542142c99bbafaca1ef7431afc5f7ee` | `9e5974b8d9833fbbf346851d816f9412800fabc8` | `f578496c76a560f553f244b91b63068ec5fe7d5c` |

PR #73 的第二个父提交是 PR #71 已完成本地验收的 HEAD；PR #71 的滚轮修复、名册布局修复及证据文件均保留在 PR #73 中，没有覆盖。

## 3. 实际测试 HEAD

| PR | 实际测试 HEAD | 说明 |
| --- | --- | --- |
| #71 | `2353c88231fb0d0fdf335aa8fc80356c26128a40` | main 集成 + 滚轮驱动修复 + 900×600 名册布局修复之后、evidence-only 提交之前 |
| #73 | `473ba239af07f67c398f2d9c2fcc2d8398e921bc` | PR #71 集成 + 行为测试 + 时间控件布局修复之后、evidence-only 提交之前 |

证据提交（不改变测试 HEAD）：PR #71 `f578496c76a560f553f244b91b63068ec5fe7d5c`，PR #73 为本报告所在提交。

## 4. 命令、退出码与断言

所有 suite 的命令模式：

```bash
APPDATA=<isolated> <BIN> --headless --path <worktree>/godot <scene> -- [args] --uf-suite-id=<name>
```

GUI 命令模式：

```bash
APPDATA=<isolated> <BIN> --path <worktree>/godot \
  --windowed --resolution <WxH> --position 0,0 \
  res://scenes/dev/player_hud_test.tscn -- \
  --uf-hud-window=<WxH> --uf-hud-shot-prefix=<evidence>/shots/issue7X_ \
  --uf-suite-id=<name>
```

### PR #71（HEAD `2353c88`）

| suite / 关键参数 | exit | 断言 | 结果 |
| --- | ---: | --- | --- |
| `--import` | 0 | — | PASS |
| `player_hud_test.tscn` | 0 | 43/43 | PASS |
| `readability_test.tscn` | 0 | 69/69 | PASS |
| `work_identity_test.tscn` | 0 | 120/120 | PASS |
| `work_identity_roster_test.tscn --uf-identity-mode=roster` | 0 | 26/26 | PASS |
| `ux01_test.tscn` | 0 | 83/83 | PASS |
| `camera_control_test.tscn` | 0 | 57/57 | PASS |
| `build_test.tscn` | 0 | 66/66 | PASS |
| `building_research_test.tscn --uf-02c-mode=full --uf-save-slot=mvp02c_a` | 0 | 201/201 | PASS |
| `placement_legality_test.tscn` | 2 | 17/25 | FAIL（既有基线） |
| GUI 1280×720 | 0 | 66/66 | PASS |
| GUI 900×600 | 0 | 66/66 | PASS |

### PR #73（HEAD `473ba23`）

| suite / 关键参数 | exit | 断言 | 结果 |
| --- | ---: | --- | --- |
| `--import` | 0 | — | PASS |
| `player_hud_test.tscn --uf-hud-mode=speed_behavior` | 0 | 28/28 | PASS |
| `player_hud_test.tscn` | 0 | 56/56 | PASS |
| `simulation_clock_test.tscn` | 0 | 27/27 | PASS |
| `rest_loop_test.tscn` | 0 | 83/83 | PASS |
| `plant_ecology_test.tscn` | 0 | 116/116 | PASS |
| `persistence_test.tscn` | 0 | 178/178 | PASS |
| `autonomous_work_test.tscn` | 0 | 75/75 | PASS |
| `autonomous_work_duplicate_test.tscn --uf-work-mode=dup` | 0 | 2/2 | PASS |
| `work_identity_test.tscn` | 0 | 120/120 | PASS |
| `work_identity_roster_test.tscn --uf-identity-mode=roster` | 0 | 26/26 | PASS |
| `ux01_test.tscn` | 0 | 83/83 | PASS |
| `camera_control_test.tscn` | 0 | 57/57 | PASS |
| `readability_test.tscn` | 0 | 69/69 | PASS |
| `build_test.tscn` | 0 | 66/66 | PASS |
| `building_research_test.tscn --uf-02c-mode=full --uf-save-slot=mvp02c_a` | 0 | 201/201 | PASS |
| `placement_legality_test.tscn` | 2 | 17/25 | FAIL（既有基线） |
| GUI 1280×720 | 0 | 92/92 | PASS |
| GUI 900×600 | 0 | 92/92 | PASS |

规程原文缺少两个必需参数：roster 场景需 `--uf-identity-mode=roster`，building research 需 `--uf-02c-mode=full --uf-save-slot=mvp02c_a`；补齐后 PASS。详细 stdout/stderr/exit/manifest 位于各自 `runs/head-*/` 目录。

## 5. 倍率行为级证据（PR #73 新增）

`speed_behavior` 模式在唯一 SimulationClock 路径上，以相同夹具、相同 80 帧、相同 0.05s wall delta 比较 1x/2x/3x：

- 模拟时间：4.000 / 8.000 / 12.000（1:2:3）
- 实际位移：47.60 / 91.92 / 140.79 px（未到达 192px 终点，无位置上限掩盖）
- 采矿产出：4 / 7 / 12 单位；每次消耗都与地面新增数量一致，无重复提交或丢失；2x 少 1 周期为帧量化容差内
- 食物消耗：0.013889 / 0.027778 / 0.041667；精力消耗：0.006667 / 0.013333 / 0.020000
- 植物生物量增量：0.387 / 0.650 / 1.762，按模拟时间增长并受 0.25s tick 与 chunk 轮询量化
- Pause 后连续 12 帧：上述全部状态不变；Resume 后 80 帧全部重新推进

未改变生产模拟规则；未新增测试框架。

## 6. GUI 实值与关键截图

| PR | 分辨率 | screen | window | viewport |
| --- | --- | --- | --- | --- |
| #71 | 1280×720 | 1920×1080 | 1280×720 | 1280×720 |
| #71 | 900×600 | 1920×1080 | 900×600 | 900×600 |
| #73 | 1280×720 | 1920×1080 | 1280×720 | 1280×720 |
| #73 | 900×600 | 1920×1080 | 900×600 | 900×600 |

关键截图（均非空）：

- `docs/technical/evidence/pr-71-local-acceptance/runs/head-2353c88231fb/gui_1280x720/shots/issue70_04_management_and_colonists.png`
- `docs/technical/evidence/pr-71-local-acceptance/runs/head-2353c88231fb/gui_900x600/shots/issue70_04_management_and_colonists.png`
- `docs/technical/evidence/pr-72-local-acceptance/runs/head-473ba239af07/gui_1280x720/shots/issue72_04_management_and_colonists.png`
- `docs/technical/evidence/pr-72-local-acceptance/runs/head-473ba239af07/gui_1280x720/shots/issue72_05_time_controls_paused.png`
- `docs/technical/evidence/pr-72-local-acceptance/runs/head-473ba239af07/gui_1280x720/shots/issue72_06_time_controls_speed_3x.png`
- `docs/technical/evidence/pr-72-local-acceptance/runs/head-473ba239af07/gui_900x600/shots/issue72_06_time_controls_speed_3x.png`

## 7. stderr 中仍存在的问题

- 每个进程都有 `ERROR: Capture not registered: 'beehave'.`、退出时 ObjectDB 泄漏警告和 `resources still in use at exit`；既有引擎/插件清理问题，未修复。
- 两个 PR 的 `import.stderr.log` 都仍报告 `res://scripts/world/power_grid.gd` 的三处静态函数解析错误；既有问题，本轮未改该脚本。
- `persistence`、`building_research`、`autonomous_work_dup` 中大量 `WorldSave ... load failed`、`rename error 1`、重复 colonist id 等错误是测试主动注入的损坏存档/失败写入/重复 id 路径，属于预期失败证据。
- GUI 截图中 `2x` 按钮显示 `2 倍`，来自模板插件 `menus_translations.csv` 的既有翻译键；Pause/Resume 英中文本身正确，本轮未改本地化表。

## 8. 生产代码缺陷与修复提交

1. `22452fbfee422b40c5d819ac15317a6819f301a8`（测试驱动）：合成滚轮 press 缺少 release，导致后续 Work 按钮和殖民者条点击被吞掉；补齐 press/release，未放宽断言。
2. `2353c88231fb0d0fdf335aa8fc80356c26128a40`（生产）：900×600 下名册与工具栏重叠 10px；按工具栏实际底边计算名册顶边。
3. `473ba239af07f67c398f2d9c2fcc2d8398e921bc`（生产）：时间控件最小宽度超出 offset 盒，右缘越界且 3x 不可点击；按实测最小尺寸定位并保持在状态行上方。
4. 行为倍率测试本身未发现移动、工作、需求、生态的生产缺陷，没有为迎合测试改动模拟规则。

## 9. 未完成 / 基线红

- `placement_legality_test.tscn`：PR #71 与 #73 均为 17/25、exit=2，与 `docs/technical/evidence/issue-52/regressions/baseline_summary.txt` 记录的本地化断言基线一致，不是本轮新回归；未修复既有测试写死英文子串的问题。
- headless 场景使用 64×64 合成 viewport，无法容纳桌面 HUD；真实窗口布局断言只在两个 GUI suite 执行，已记录实际 viewport。
- PR 未合并、Issue 未关闭，两个 PR 保持 Draft。
