## Issue #13：统一模拟时钟与 world_time 持久化

基线：`origin/main` @ `33c48b0`；分支 `feat/issue-13-simulation-clock`。PR 保持 open，不合并，不推 main。

### 问题

1. `_commit_session()` 把 `world_time` 写死为 `0.0`，存档里永远没有真实世界时间。
2. `Colonist._process(delta)` 各自使用节点帧时间，没有统一时间源，也无法暂停。
3. 仓库没有 SimulationClock 服务。

### 实现

- 新增 `scripts/world/simulation_clock.gd`：`RefCounted` 世界级时钟，提供 `advance(delta)`、`simulation_delta`、`world_time`、`set_paused/is_paused`、`reset()`、`restore_time()`。暂停 / 非法 / 负 delta 返回 0，不做离线补偿。
- `colony_exploration.gd` 每帧先推进时钟，再把同一个 delta 逐一交给 `colonist.simulate(delta)`；移除了殖民者自己的 `_process(delta)` 时间源。读档失败的世界不推进时钟。
- `_commit_session()` 接受目标槽自己的 `world_time`：本槽用当前时钟，跨槽切换用目标槽读出的时间；切换 / `load_slot()` 成功后时钟 adopt 对应槽时间，`start_new_world()` 归零。`WorldSave` 根版本仍为 3，`load_world()` 补一条校验（缺字段当 0；存在但非法则整档拒绝）。
- 新增测试场景 `scenes/dev/simulation_clock_test.tscn` 与 `scripts/dev/simulation_clock_driver.gd`（full / verify 两模式）。未改 ChunkStreamer 或殖民者系统结构，未扩展导航 / 自动调度 / 生存需求。

### 修改文件

代码：
- `scripts/world/simulation_clock.gd`（新增）
- `scripts/dev/simulation_clock_driver.gd`（新增）
- `scenes/dev/simulation_clock_test.tscn`（新增）
- `scripts/dev/colonist.gd`（`_process(delta)` → `simulate(delta)`）
- `scripts/dev/colony_exploration.gd`（时钟 tick、暂停 API、存档/切槽/读档时间接线）
- `scripts/world/world_save.gd`（`world_time` 读取校验，无格式版本变化）

文档与证据：
- `docs/technical/issue-13-simulation-clock.md`
- `docs/technical/evidence/issue-13/`（stdout/stderr 日志、JSON 报告、回归摘要）

### 测试命令与真实结果

环境：Godot Engine v4.7.2 stable（`ed1daf0bf`），Windows 10；`G=D:/工具/Godot_v4.7.2-stable_win64_console.exe`，`P=E:/Unbroken-Frontier/maaack's-game-template`，`S=res://scenes/dev/simulation_clock_test.tscn`。
Commit：`e7de6b811a076060da3073c430a346596cda7982`（base `33c48b00eae006eb0c8f8c0b0dd273665fc2591f`）；HEAD 映射见 `RUN_HEAD.md`。

```
"$G" --headless --path "$P" "$S" -- --uf-clock-mode=full                 # 24/24
"$G" --path "$P" "$S" -- --uf-clock-mode=full                            # 24/24
"$G" --headless --path "$P" "$S" -- --uf-clock-mode=verify \
  --uf-autoload-save --uf-save-slot=clock_a                               # 8/8  (冷启动独立进程)
```

回归（全部 real-run，`ok=true`）：MVP-01 31/31 headless + 31/31 graphical + default speed 96.0；MVP-02A 174/174；MVP-02B 148/148 ×2；MVP-02C-A 166/166 ×2、prepare 9/9 → verify 19/19、broken-start 20/20 ×9；tile budget 28；chunk core 12；save roundtrip native/vecs 19 ×2；ECS facade native/vecs 17 ×2。原始输出见证据目录的 `*.log` 与 `regression_summary.txt`。

冷启动证据：`clock_a` 文件里 `world_time=0.820481`；新进程 `_ready` 后、首帧前读到的时钟就是 `0.820481`（`cold_start_restores_world_time`），60 帧后累加到 `1.695679`；暂停 20 帧不变，恢复后继续增加。

槽隔离证据：`slot_b_independent_time A=0.871914 B=0.439262`，`load_slot_a_restores_time` / `load_slot_b_restores_time` / `switch_slot_does_not_bleed_time` 均通过；旧档缺 `world_time` 读成 0；非法值整档拒绝。

反证（临时改坏、重跑、还原）：写死 `save_world(..., 0.0, ...)` → 21/24（3 项存档时间断言红）；殖民者忽略统一 delta → 22/24（移动与工作周期红）；跳过读档 `restore_time()` → 冷启动 7/8。均已还原并在还原后的工作树上重跑正式套件。

### 尚存问题

- 只接入了殖民者移动与采矿/研究工作周期；需求、生态、怪物等未来系统接入各自实施时完成。
- 没有倍速 / 日夜 / 日历 / 离线进度（Issue #13 明确排除）。
- 工作周期进度本身仍未持久化，读档后未完成周期从头开始（原有行为，未在本任务范围内改变）。
