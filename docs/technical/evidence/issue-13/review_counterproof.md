# PR #14 审查修复：反证记录

以下三次均为**临时把代码改坏 → 重跑 `--uf-clock-mode=full` → 立即还原**，目的是证明新增断言不是空转。正式证据（日志/JSON）只来自还原后的最终代码。

## 1. 移除非正 delta 守卫

临时把 `Colonist.simulate()` 开头的

```gdscript
if not is_finite(delta) or delta <= 0.0:
    return
```

删掉，使旧行为恢复：暂停帧仍会判断 `dist <= 1.0`、吸附并清目标。

结果：

```text
[FAIL] pause_near_target_keeps_state pos (66.2886, 24.0) -> (66.7886, 24.0), move_target (66.7886, 24.0) -> (66.7886, 24.0), has_move=false, work_target=false, progress=0.000000 -> 0.000000
[CLOCK_RESULT] ok=false passed=26/27 mode=full
```

结论：`pause_near_target_keeps_state` 确实覆盖“距目标不足 1px 时暂停”的回归。守卫已还原。

## 2. 暂停期间仍推进活动工作周期

临时把 `_advance_simulation()` 改成暂停时给殖民者传节点 `delta` 而非时钟的 0：

```gdscript
colonist.call("simulate", delta if bool(simulation_clock.call("is_paused")) else sim_delta)
```

结果：

```text
[FAIL] pause_freezes_movement from=(50.9712, 24.0) to=(184.0, 24.0)
[FAIL] pause_near_target_keeps_state pos (184.0, 24.0) -> (184.5, 24.0), move_target (184.5, 24.0) -> (184.5, 24.0), has_move=false, work_target=false, progress=0.000000 -> 0.000000
[FAIL] pause_freezes_work progress=0.006159/1.000 -> 0.142451/1.000 ore=5 time=0.546739->0.546739 pos=(40.0, 24.0)->(40.0, 24.0)
[CLOCK_RESULT] ok=false passed=24/27 mode=full
```

结论：`pause_freezes_work` 在真正处于 `0 < progress < period` 的活动周期上运行，能抓到进度变化；不是旧版那种 `progress=0.000/0.000` 的空断言。控制器已还原。

## 3. 无法进入工作周期时显式失败

临时把驱动的 `ORE_TILE` 从 `(3,1)` 改成不存在矿石的 `(20,1)`，让采矿命令无法建立活动工作周期。

结果：

```text
[FAIL] mine_command_accepted
[FAIL] work_cycle_reached_active_state never reached 0<progress<period within 240 frames: { "has_target": false, "working": false, "tile": (0, 0), "progress": 0.0, "progress_seconds": 0.0, "period_seconds": 1.0, "work_kind": "", "has_move_target": false, "move_target": (62.2484, 24.0) }
[CLOCK_RESULT] ok=false passed=13/15 mode=full
```

结论：等待超时会记录失败并提前结束，不会继续跑一个零进度断言。驱动已还原。
