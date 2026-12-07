# PR #69 本地验收记录（Godot 4.7.2 / Windows）

## 结论

**FAIL / 待独立审查**。不得以本次结果合并 PR #69，也未修改 main 或任何功能代码。

- Issue #25 的 15 套回归：PASS（15/15），runner 负向守卫 13/13，夹具预检 2/2。
- Issue #33 三个美术阶段：`art_unit` PASS、`art_shot` PASS、**`art_scene` FAIL**（首轮 50/52，exit=1）。
- Issue #33 内嵌的 15 套回归：PASS（15/15），runner 负向守卫 13/13，夹具预检 2/2。
- `art_scene` 在相同 HEAD、相同 Godot 版本、全新隔离 APPDATA 下单独复跑 PASS（52/52，exit=0）；这是间歇性失败，不能抵消首轮失败。

## 精确环境

| 项目 | 值 |
| --- | --- |
| PR | #69（Draft，open） |
| 分支 | `fix/issue-36-test-runner-result-contract` |
| 测试 HEAD | `cf50b99bc447224080a256b7f99e0d596830e3a4` |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 引擎路径 | `D:/工具/Godot_v4.7.2-stable_win64_console.exe` |
| 镜像仓库 | `E:/UF-PR-Validation/uf-origin.git` |
| 隔离 worktree | `E:/UF-PR-Validation/pr69`（detached，未改正常工作目录） |
| 隔离 APPDATA | `E:/UF-PR-Validation/pr69-iso/issue25_appdata`、`E:/UF-PR-Validation/pr69-iso/issue33_iso/appdata`、`E:/UF-PR-Validation/pr69-iso/issue33_iso/regression` |
| Bash 语法检查 | `bash -n` 通过：`run_issue33.sh`、`issue-25/run_regression.sh`、`validate_suite_result.sh` |

## 执行命令

```bash
# Issue #25
APPDATA=E:/UF-PR-Validation/pr69-iso/issue25_appdata \
UF_TEST_APPDATA=E:/UF-PR-Validation/pr69-iso/issue25_appdata \
BIN='D:/工具/Godot_v4.7.2-stable_win64_console.exe' \
PROJ=E:/UF-PR-Validation/pr69/godot \
OUT=E:/UF-PR-Validation/pr69/docs/technical/evidence/pr-69-local-acceptance/issue25 \
bash docs/technical/evidence/issue-25/run_regression.sh

# Issue #33（含三阶段和内嵌 15 套回归）
APPDATA=E:/UF-PR-Validation/pr69-iso/issue33_iso/appdata \
BIN='D:/工具/Godot_v4.7.2-stable_win64_console.exe' \
PROJ=E:/UF-PR-Validation/pr69/godot \
ISO=E:/UF-PR-Validation/pr69-iso/issue33_iso \
SLOT=issue33_local_acceptance \
OUT=E:/UF-PR-Validation/pr69/docs/technical/evidence/pr-69-local-acceptance/issue33 \
bash docs/technical/evidence/issue-33/run_issue33.sh

# 对首轮 art_scene 失败的诊断性复跑（不是替换验收结果）
APPDATA=E:/UF-PR-Validation/pr69-iso/art_scene_retry/appdata \
'D:/工具/Godot_v4.7.2-stable_win64_console.exe' --headless \
  --path E:/UF-PR-Validation/pr69/godot \
  res://scenes/dev/art_scene_test.tscn -- \
  --uf-art-mode=scene \
  --uf-head=cf50b99bc447224080a256b7f99e0d596830e3a4 \
  --uf-suite-id=art_scene_retry
```

所有舞台均按仓库 runner 契约判定：**进程退出码 + 唯一一条 `[UF_SUITE_RESULT]` 必须通过**。日志中的标记只作上下文，不作为通过依据。

## ISSUE #25 详细结果

- runner 退出码：`issue25/runner.exit` = 0；总日志：`issue25/runner.stdout.log`、`issue25/runner.stderr.log`。
- 导入：`issue25/import.exit` = 0。
- 每套结果均保留独立 `<name>.stdout.log`、`<name>.stderr.log`、`<name>.exit`、`<name>.validate.*`。

| 套件 | exit | 结构化断言 |
| --- | --- | --- |
| eco_full | 0 | 116/116 |
| eco_legacy | 0 | 12/12 |
| eco_broken | 0 | 8/8 |
| eco_shot | 0 | 7/7 |
| sd01_full | 0 | 75/75 |
| sd01_verify | 0 | 5/5 |
| sd01_broken | 0 | 4/4 |
| sd01_dup | 0 | 2/2 |
| sd01_shot | 0 | 7/7 |
| mvp01_auto | 0 | 31/31 |
| clock_full | 0 | 27/27 |
| nav_full | 0 | 31/31 |
| mvp02a_persist | 0 | 178/178 |
| mvp02b_ore | 0 | 150/150 |
| mvp02c_a | 0 | 201/201 |

Runner 负向控制（9 项结构化契约 + 3 项依赖门 + 1 项缺失夹具进程控制）共 13 项全部按预期执行/拒绝；夹具预检 `eco_legacy_fixtures`、`eco_broken_fixtures` 均 exit=0。

## ISSUE #33 详细结果

- 总 runner：`issue33/runner.exit` = **1**；总日志：`issue33/runner.stdout.log`、`issue33/runner.stderr.log`。
- 导入：`issue33/import.exit` = 0。
- 内嵌回归日志：`issue33/regression.log`、`issue33/regression.exit` = 0；其内部 15 套日志/退出码/截图在 `issue33/regression/`。

| 阶段 | exit | 结果 |
| --- | --- | --- |
| art_unit | 0 | PASS |
| art_scene | 1 | **FAIL**：`total=52 passed=50 failed=2 ok=false` |
| art_shot | 0 | PASS |
| regression（15 套） | 0 | PASS |

首轮 `art_scene` 失败的两条断言（`issue33/art_scene.stdout.log`）：

```text
[ART_CHECK] negative_tiles_visible=false state=1
[ART_CHECK] negative_rows_are_terrain=false 25 rows outside expectation
[UF_SUITE_RESULT] suite=art_scene total=52 passed=50 failed=2 ok=false
```

诊断性复跑（`issue33/art_scene_retry.stdout.log`）：

```text
[ART_CHECK] negative_tiles_visible=true state=2
[ART_CHECK] negative_rows_are_terrain=true 0 rows outside expectation
[UF_SUITE_RESULT] suite=art_scene_retry total=52 passed=52 failed=0 ok=true
```

### 失败分类与未解决问题

- **分类：测试稳定性 / 时序问题（待独立审查）**，不是已确认的功能代码回归，也不是环境问题。相同 HEAD、相同引擎、全新 APPDATA 下一次失败一次通过。
- 可能机制：`art_integration_driver.gd:401` 使用 `debug_move_colonist_keep_work()` 把殖民者传送到负坐标，但该接口只改 `global_position` 并保留原工作目标；若殖民者在雾状态稳定为 2 前离开，负坐标区域保持 `state=1`，渲染走 dim row（9），于是 `negative_tiles_visible` 与 `negative_rows_are_terrain` 同时失败。
- 未做代码修复。是否应在测试夹具中冻结殖民者工作，或产品雾状态需要更及时更新，应交由独立审查决定。
- 由于 `art_scene` 首轮失败，本次 PR #69 验收结论为 **FAIL**，不能标为 PASS。

## GUI 截图与证据文件

- `issue33/shots/`：01_main_menu.png、02_colony_terrain.png、03_terrain_closeup.png、04_fog_edge.png、05_research_bench.png。
- `issue33/regression/`：eco_plants.png、eco_harvested.png、eco_corrupted.png、sd01_dispatch.png、sd01_working.png、sd01_mining_off.png、sd01_ranking_incomplete.png。
- `issue25/`：eco_plants.png、eco_harvested.png、eco_corrupted.png、sd01_dispatch.png、sd01_working.png、sd01_mining_off.png、sd01_ranking_incomplete.png。
- 每套 stdout/stderr/exit、runner stdout/stderr/exit、导入 stdout/stderr/exit、结构化校验 stdout/stderr 均保留在本目录。

## 边界声明

- 未合并任何 PR，未修改 main，未修改功能代码，未覆盖用户正常存档。
- 所有 Godot 进程均使用隔离 APPDATA；`user://` 与存档槽位均落在 `E:/UF-PR-Validation/pr69-iso/` 下。
- 本报告全部结果来自本地 Godot 实测，不是 mock。

---

# 复验记录：新 HEAD `555e54d946c000788b14c01191c1c2ad6ed527ad`

本章为追加记录；上方旧 HEAD `cf50b99...` 的首轮 50/52 失败和 52/52 诊断复跑记录保持不变。

## 精确复验环境

| 项目 | 值 |
| --- | --- |
| 镜像仓库 | `E:/UF-PR-Validation/uf-origin.git`（未使用损坏的 `E:/Unbroken-Frontier`） |
| 分支 | `fix/issue-36-test-runner-result-contract` |
| fetch 后分支 HEAD | `555e54d946c000788b14c01191c1c2ad6ed527ad`（与要求一致） |
| 隔离 worktree | `E:/UF-PR-Validation/pr69-r2`（detached） |
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| 本轮证据根目录 | `docs/technical/evidence/pr-69-local-acceptance/head-555e54d/` |
| Bash 语法检查 | `run_issue33.sh`、`run_regression.sh`、`validate_suite_result.sh` 均通过 |
| 资源导入 | `head-555e54d/import.exit` = 0 |

## 1. 负坐标场景稳定性（连续三次，独立 APPDATA）

三次均使用同一精确 HEAD 与同一 Godot，唯一 suite-id 与全新 APPDATA：

| 运行 | suite-id | APPDATA | exit | `[UF_SUITE_RESULT]` |
| --- | --- | --- | --- | --- |
| run1 | `art_scene_stab_1` | `head-555e54d/art_scene_stability/run1/appdata` | 0 | `suite=art_scene_stab_1 total=52 passed=52 failed=0 ok=true` |
| run2 | `art_scene_stab_2` | `head-555e54d/art_scene_stability/run2/appdata` | 0 | `suite=art_scene_stab_2 total=52 passed=52 failed=0 ok=true` |
| run3 | `art_scene_stab_3` | `head-555e54d/art_scene_stability/run3/appdata` | 0 | `suite=art_scene_stab_3 total=52 passed=52 failed=0 ok=true` |

四次重点断言在三次运行中均为 true（`runN/stdout.log`）：

```text
[ART_CHECK] negative_tiles_visible=true state=2
[ART_CHECK] negative_rows_are_terrain=true 0 rows outside expectation
[ART_CHECK] negative_variants_follow_formula=true 0 mismatches
[ART_CHECK] negative_reload_stable=true 0/9 changed
```

每次均单独保留 `manifest.txt`（精确 HEAD、APPDATA、suite-id、引擎版本）、`stdout.log`、`stderr.log`、`exit`。三次全部通过；没有以其中一次成功覆盖其他失败。

## 2. 完整 Issue #33 runner

- runner：`head-555e54d/issue33/runner.exit` = 0
- 总日志：`head-555e54d/issue33/runner.stdout.log`、`runner.stderr.log`
- 导入：`head-555e54d/issue33/import.exit` = 0
- 内嵌回归：`head-555e54d/issue33/regression.exit` = 0，日志 `regression.log`

| 阶段 | exit | 结论 |
| --- | --- | --- |
| art_unit | 0 | PASS |
| art_scene | 0 | PASS |
| art_shot | 0 | PASS |
| regression（15 套） | 0 | PASS |

内嵌 Issue #25 回归：15/15 套件均满足“进程退出码 0 + 唯一 `[UF_SUITE_RESULT]`”；`RUNNER_GUARDS total=13 failed=0`；`eco_legacy_fixtures`、`eco_broken_fixtures` 两项夹具预检均 PASS。结论：`ISSUE33 SWEEP PASS: all 4 stages and nested regression contract passed`。

GUI 截图已生成且非空：`issue33/shots/01_main_menu.png`、`02_colony_terrain.png`、`03_terrain_closeup.png`、`04_fog_edge.png`、`05_research_bench.png`，以及 `issue33/regression/` 下 7 张回归截图。

## 3. 本轮结论

新 HEAD `555e54d9...` 的复验结论为 **PASS**：负坐标场景连续三次稳定通过，完整 Issue #33 runner（含 15 套回归、13 项 runner 守卫、2 项夹具预检）全部通过。旧 HEAD 的失败记录保留，不同 HEAD 的结论不互相覆盖。

本轮未修改任何功能代码，未改 main，未合并 PR，未覆盖用户正常存档；所有 Godot 进程使用新隔离 APPDATA/ISO/输出目录。
