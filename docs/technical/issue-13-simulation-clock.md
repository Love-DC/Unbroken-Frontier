# Issue #13：统一模拟时钟与 world_time 持久化

来源：GitHub Issue #13（`feat(world): add shared simulation clock and persist world time`）；规格依据 `docs/production/specs/world-and-simulation-foundation.md` §5.4、§6.1、§8.3。
状态：已实现并通过 PR #14 审查修复后的 Godot 实测；PR 保持 open，不合并，不推 main。
基线：`origin/main` @ `33c48b0`（分支 `feat/issue-13-simulation-clock`）。最终提交映射见 `evidence/issue-13/RUN_HEAD.md`。

## 1. 修复的问题

- `colony_exploration.gd::_commit_session()` 调用 `save_world(..., 0.0, ...)`，把 world_time 写成常量，读档只能拿到 0。
- `Colonist._process(delta)` 直接以节点帧时间推进移动与工作周期，没有统一时间源。
- 仓库没有 SimulationClock 服务，暂停无法冻结世界时间。

PR #14 审查另指出两个残余问题，本轮已修复：

- `Colonist.simulate(0)` 在距目标 `<= 1px` 时仍会吸附到目标并清除移动目标，暂停帧并非真正 no-op。
- `pause_freezes_work` 在发出采矿命令后立即暂停，日志为 `progress=0.000/0.000`，没有证明活动工作周期可以暂停。

## 2. 实现

### 2.1 SimulationClock（新增 `scripts/world/simulation_clock.gd`）

纯 `RefCounted` 服务，不依赖场景树顺序：

| API | 语义 |
| --- | --- |
| `advance(delta)` | 唯一时间源；返回本帧 `simulation_delta`。暂停 / 非法 / 负 delta 返回 0，不累计时间 |
| `world_time` | 当前存档槽累计模拟秒数，只在 `advance()` 中增加 |
| `simulation_delta` | 最近一帧的模拟 delta，暂停时为 0 |
| `set_paused(v)` / `is_paused()` | 暂停 / 继续控制 |
| `reset()` | 新世界从 0 开始，清除暂停与累计帧数 |
| `restore_time(value)` | 从存档恢复；缺失/null 当 0；非数字、负数、非有限值拒绝 |

没有墙钟补偿，也没有离线模拟：进程没运行时不推进世界时间。

### 2.2 单一接入点

- `colony_exploration.gd` 在 `_ready()` 创建时钟；每帧 `_process(delta)` 先 `clock.advance(delta)`，再把返回的 delta 逐一传给 `colonist.simulate(sim_delta)`。
- `colonist.gd` 删除 `_process(delta)`，改为 `simulate(delta)`：移动和采矿/研究工作周期都只消费传入的统一 delta。
- 暂停期间时钟 delta 为 0：时间、殖民者位置、工作进度同时冻结，恢复后从暂停点继续，不补算暂停时长。
- **审查修复**：`simulate(delta)` 开头对 `not is_finite(delta) or delta <= 0.0` 直接 `return`。这样 `dist <= 1.0` 的吸附分支、移动目标、工作目标与 `work_progress` 在暂停帧全部不变；正常 delta 下行为不变。
- 读档失败的世界不推进时钟（`_load_failed` 时向时钟送 0）。

### 2.3 存档与槽位隔离

- `_commit_session()` 增加 `world_time_value` 参数：本槽保存用当前时钟；跨槽切换时旧槽写旧槽时间，目标槽写从目标槽读出的时间，绝不用当前槽时间覆盖。
- `_switch_slot_and_save()` 在切换提交成功后才把时钟 adopt 成目标槽时间；`load_slot()` 同样恢复对应槽时间；`start_new_world()` 把时钟 `reset()` 为 0。
- 控制器暴露 `simulation_time()`、`simulation_delta()`、`set_simulation_paused()`、`is_simulation_paused()`、`simulation_clock_service()` 供测试与 UI 使用。
- `WorldSave.save_world()` 的 `world_time` 参数原样写入（存档根版本仍为 3，无格式变更）；`load_world()` 补一条校验：字段缺失（v1/v2/早期 v3）合法并当 0，但存在且非法时整档拒绝。

### 2.4 测试可见状态

`colonist_work_state()` 保留历史字段 `progress`（0..1 比例），并新增只读字段：

- `progress_seconds` / `period_seconds`：用于证明 `0 < work_progress < work_period` 的活动周期；
- `has_move_target` / `move_target`：用于证明临界距离暂停时移动目标没有被清掉；
- `work_kind`：用于确认暂停前后仍是同一类工作。

这些字段不改变游戏逻辑，也不影响旧测试对 `progress` 的使用。

## 3. 测试

`scenes/dev/simulation_clock_test.tscn` + `scripts/dev/simulation_clock_driver.gd`，两种模式：

- `--uf-clock-mode=full`：27 项断言
  - 新世界从 0、默认未暂停；连续帧累计 world_time，逐帧 delta 之和与累计值一致；
  - 暂停冻结时间 / delta / 移动，恢复不补算；
  - **临界距离暂停**：目标距殖民者 0.5px 时暂停 20 帧，位置、`has_move_target`、目标向量、工作目标和进度均不变；恢复后正常吸附完成；
  - **活动工作周期暂停**：先等殖民者走到工作点并积累 `0 < progress_seconds < period_seconds`，若 240 帧内达不到就写入失败并提前结束；暂停 20 帧验证时间 / 进度 / 矿物 / 位置不变，恢复后矿物从 5 变为 4；
  - 真实 world_time 写盘；A/B 槽独立计时并各自读回；跨槽保存不串时间；
  - 旧档缺字段从 0 开始；非法 world_time 整档拒绝。
- `--uf-clock-mode=verify --uf-autoload-save --uf-save-slot=clock_a`：8 项断言，独立进程冷启动读回磁盘上的 world_time，确认不是 0、不补离线时间、暂停仍生效、恢复后继续累加。

报告：`docs/technical/evidence/issue-13/`，含 stdout/stderr 日志与 JSON 报告。

## 4. 反证（临时改坏、重跑、还原）

原有三组（历史说明）：

- `_commit_session()` 写死 `0.0` → 三项存档时间断言失败。
- `Colonist.simulate()` 忽略传入 delta → 移动与工作周期断言失败。
- 启动读档跳过 `restore_time()` → 冷启动恢复断言失败。

本轮新增三组，详细输出见 `evidence/issue-13/review_counterproof.md`：

- 删除非正 delta 守卫 → `pause_near_target_keeps_state` 失败，26/27。
- 暂停时仍给殖民者传节点 delta → `pause_freezes_work` 从 `0.006159` 涨到 `0.142451`，同时移动断言失败，24/27。
- 把矿 tile 改到不存在的位置 → `work_cycle_reached_active_state` 显式失败并提前结束，13/15。

六处临时改动均已还原，正式套件在还原后的工作树上重跑。

## 5. 实测结果

环境：Godot Engine v4.7.2 stable（`ed1daf0bf`），Windows 10；二进制 `D:/工具/Godot_v4.7.2-stable_win64_console.exe`。
工作目录：`E:/Unbroken-Frontier/maaack's-game-template`。最终工作树提交映射见 `evidence/issue-13/RUN_HEAD.md`。

| 运行 | 命令要点 | 结果 |
| --- | --- | --- |
| 时钟 full headless | `simulation_clock_test.tscn -- --uf-clock-mode=full` | 27/27 |
| 时钟 full graphical | 同上（无 `--headless`） | 27/27 |
| 时钟冷启动（独立进程） | `--uf-clock-mode=verify --uf-autoload-save --uf-save-slot=clock_a` | 8/8 |
| MVP-01 auto headless / graphical | `colony_exploration_test.tscn -- --uf-mvp-auto` | 31 / 31 |
| MVP-01 default speed | `colony_exploration_test.tscn -- --uf-mvp-default-speed` | ok=true，96.0 单位/秒（实测均值 96.08） |
| MVP-02A persistence | `persistence_test.tscn -- --uf-persist-mode=full --uf-mvp-speed=2400` | 174/174 |
| MVP-02B full headless / graphical | `ore_loop_test.tscn -- --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400` | 148/148、148/148 |
| MVP-02C-A full headless / graphical | `building_research_test.tscn -- --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400` | 166/166、166/166 |
| MVP-02C-A prepare → verify | `mvp02c_a_restart` 槽，相邻执行 | 9/9 → 19/19 |
| MVP-02C-A broken-start ×9 | 9 种坏档各一次 | 20/20 × 9 |
| Tile budget / chunk core / save ×2 / ECS ×2 | 见证据目录日志 | 28 / 12 / 19×2 / 17×2 |

全部 `ok=true`，无 `[FAIL]`。原始 stdout/stderr 与 JSON 报告在 `docs/technical/evidence/issue-13/`。

关键实测值（headless full）：

- `pause_near_target_keeps_state pos (59.9544, 24.0) -> (59.9544, 24.0), move_target (60.4544, 24.0) -> (60.4544, 24.0), has_move=true, work_target=false`；
- `resume_finishes_near_move target=(60.4544, 24.0) now=(60.4544, 24.0) has_move=false`；
- `work_cycle_reached_active_state progress=0.006900 period=1.000 kind=mine`；
- `pause_freezes_work progress=0.006900/1.000 -> 0.006900/1.000 ore=5 time=0.478856->0.478856 pos=(40.0, 24.0)->(40.0, 24.0)`；
- `work_cycle_uses_clock_delta ore=4 t=1.472455`。

冷启动（独立进程，读 `clock_a`）：`at_start=1.472455 file=1.472455`；60 帧后 `2.217754`；暂停 20 帧仍为 `2.217754`；恢复后 `2.286753`。槽隔离与旧档/坏档断言仍全绿，数值见 `clock_full_headless.log` 与 JSON 报告。

## 6. 未解决问题

- 本次只接入殖民者移动与采矿/研究工作周期；其他未来系统（需求、生态、怪物）接入时钟由各自系统实施时完成。
- 没有倍速档位、日夜循环、日历或离线进度，均按 Issue #13 明确排除。
- 工作进度本身仍不持久化（原有 MVP 行为），读档后未完成周期从头开始。
