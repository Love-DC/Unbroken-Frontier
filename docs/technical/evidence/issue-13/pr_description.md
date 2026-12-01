## Issue #13：统一模拟时钟与 world_time 持久化（含 PR #14 审查修复）

基线：`origin/main` @ `33c48b0`；分支 `feat/issue-13-simulation-clock`。PR 保持 open，不合并，不推 main。
审查修复提交：`ac47cdb4d38e1db6eeacea3afea19b455bcb2ee8`（初始实现 `e7de6b8...`）；HEAD 映射见 `RUN_HEAD.md`。

### 问题与实现

1. `_commit_session()` 把 `world_time` 写死为 `0.0` → 新增 `SimulationClock` 作为唯一时间源，`_commit_session()` 写真实累计时间，跨槽切换写目标槽自己的时间，读档 / 切槽恢复，`start_new_world()` 归零；`WorldSave` 仍为 v3，缺字段当 0、非法值整档拒绝。
2. 殖民者使用节点帧时间 → `colony_exploration.gd` 每帧先推进时钟再把同一 delta 交给 `colonist.simulate(delta)`，移除殖民者 `_process(delta)`。移动与采矿 / 研究工作周期共用统一 delta。
3. 无暂停机制 → `SimulationClock` 暂停返回 0，不累计、不补算暂停 / 离线时间。

**本轮审查修复：**

- `Colonist.simulate(delta)` 入口对 `not is_finite(delta) or delta <= 0.0` 直接 `return`。暂停帧不再因为 `dist <= 1.0` 而吸附位置、清除移动目标；工作目标与 `work_progress` 同样不变。
- 工作暂停测试不再在发命令后立即暂停：先等待到达工作点并进入 `0 < work_progress_seconds < work_period_seconds`；240 帧内达不到就明确失败并提前结束。暂停 20 帧同时校验 world_time / 进度 / 矿量 / 位置 / 工作种类 / 目标不变；恢复后矿量 `5 → 4`。
- `colonist_work_state()` 增加只读 `progress_seconds`、`period_seconds`、`has_move_target`、`move_target`、`work_kind`，旧 `progress`（0..1）保持兼容。

### 修改文件

代码：
- `scripts/world/simulation_clock.gd`（新增）
- `scripts/dev/simulation_clock_driver.gd`（新增，full 27 项 / verify 8 项）
- `scenes/dev/simulation_clock_test.tscn`（新增）
- `scripts/dev/colonist.gd`（统一 delta、暂停 no-op）
- `scripts/dev/colony_exploration.gd`（时钟 tick、暂停 API、存档时间接线、测试可见状态）
- `scripts/world/world_save.gd`（`world_time` 读取校验，无格式版本变化）

文档与证据：
- `docs/technical/issue-13-simulation-clock.md`
- `docs/technical/evidence/issue-13/`（stdout/stderr 日志、JSON 报告、回归摘要、`review_counterproof.md`）

### 测试命令与真实结果

环境：Godot Engine v4.7.2 stable（`ed1daf0bf`），Windows 10；`G=D:/工具/Godot_v4.7.2-stable_win64_console.exe`，`P=E:/Unbroken-Frontier/maaack's-game-template`，`S=res://scenes/dev/simulation_clock_test.tscn`。
正式结果全部来自审查修复提交 `ac47cdb`。

```
"$G" --headless --path "$P" "$S" -- --uf-clock-mode=full                 # 27/27
"$G" --path "$P" "$S" -- --uf-clock-mode=full                            # 27/27
"$G" --headless --path "$P" "$S" -- --uf-clock-mode=verify \
  --uf-autoload-save --uf-save-slot=clock_a                               # 8/8  (冷启动独立进程)
```

回归（全部 real-run，`ok=true`）：MVP-01 31/31 headless + 31/31 graphical + default speed 96.0；MVP-02A 174/174；MVP-02B 148/148 ×2；MVP-02C-A 166/166 ×2、prepare 9/9 → verify 19/19、broken-start 20/20 ×9；tile budget 28；chunk core 12；save roundtrip native/vecs 19 ×2；ECS facade native/vecs 17 ×2。无 `[FAIL]`。

新增专项实测（headless full）：

```text
[PASS] pause_near_target_keeps_state pos (59.9544, 24.0) -> (59.9544, 24.0), move_target (60.4544, 24.0) -> (60.4544, 24.0), has_move=true, work_target=false
[PASS] resume_finishes_near_move target=(60.4544, 24.0) now=(60.4544, 24.0) has_move=false
[PASS] work_cycle_reached_active_state progress=0.006900 period=1.000 kind=mine
[PASS] pause_freezes_work progress=0.006900/1.000 -> 0.006900/1.000 ore=5 time=0.478856->0.478856 pos=(40.0, 24.0)->(40.0, 24.0)
[PASS] work_cycle_uses_clock_delta ore=4 t=1.472455
```

冷启动证据：`clock_a` 文件 `world_time=1.472455`，新进程首帧前读回 `1.472455`；60 帧后 `2.217754`，暂停 20 帧不变，恢复后 `2.286753`。
槽隔离证据：`slot_b_independent_time A=1.472455 B=0.420094`、`load_slot_a_restores_time t=1.472455`、`load_slot_b_restores_time t=0.420094`、`switch_slot_does_not_bleed_time A=1.472455 B=0.420094`；旧档缺字段读 0，非法值整档拒绝。

反证（临时改坏、重跑、还原，详见 `review_counterproof.md`）：删掉非正 delta 守卫 → `pause_near_target_keeps_state` 失败，26/27；暂停仍给殖民者传节点 delta → `pause_freezes_work` 从 0.006159 涨到 0.142451，24/27；矿 tile 不存在 → `work_cycle_reached_active_state` 显式失败并提前结束。六处临时改动均还原，正式日志只来自最终代码。

### 尚存问题

- 只接入殖民者移动与采矿/研究工作周期；需求、生态、怪物等未来系统接入各自实施时完成。
- 没有倍速 / 日夜 / 日历 / 离线进度（Issue #13 明确排除）。
- 工作周期进度本身仍未持久化，读档后未完成周期从头开始（原有行为，未在本任务范围内改变）。
