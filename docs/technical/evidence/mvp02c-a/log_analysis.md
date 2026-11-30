# MVP-02C-A 日志分析

分支：`feat/mvp-02c-a-build-research`
运行 HEAD：见 `RUN_HEAD.txt`（本轮被测代码提交 `b3a071d`）
环境：Godot `4.7.2.stable.official.ed1daf0bf` / Windows
方法：每次运行把 stdout 与 stderr 分开保存为 `*.stdout.log` / `*.stderr.log`，逐份统计
`^ERROR:`、`^WARNING:`、`SCRIPT ERROR`、`Parse Error`、`budget exceeded`、`^[FAIL]`。
JSON 报告的 `ok=true` **不**作为日志干净的证据，两者分别核对。

正式运行 24 次（48 份日志）+ 反向验证三轮共 7 次（14 份日志）= 31 次、62 份日志。
三轮反证跑在不同提交上，按 `counterproof_r3_*` / `counterproof_r2_*` / `counterproof_*` 分开列出，
不与正式运行的 HEAD 混用。

## 1. 逐份计数（正式运行）

| 日志 | ERROR | WARNING | SCRIPT ERROR | Parse Error | budget exceeded | [FAIL] | [PASS] |
|---|---|---|---|---|---|---|---|
| `c_a_full_headless.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_full_headless.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 166 |
| `c_a_full_graphical.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_full_graphical.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 172 |
| `c_a_restart_prepare.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_restart_prepare.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 9 |
| `c_a_restart_verify.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_restart_verify.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 19 |
| `c_a_broken_missing-colony.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_broken_missing-colony.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 20 |
| `c_a_broken_duplicate-building.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_broken_duplicate-building.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 20 |
| `c_a_broken_overlap.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_broken_overlap.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 20 |
| `c_a_broken_bad-research.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_broken_bad-research.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 20 |
| `c_a_broken_id-rollback.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_broken_id-rollback.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 20 |
| `c_a_broken_deposits.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_broken_deposits.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 20 |
| `c_a_broken_missing-progress.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_broken_missing-progress.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 20 |
| `c_a_broken_locked-full-progress.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_broken_locked-full-progress.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 20 |
| `c_a_broken_locked-partial-progress.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | — |
| `c_a_broken_locked-partial-progress.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 20 |
| `persistence_full.stderr.log` | 11 | 0 | 0 | 0 | 0 | 0 | — |
| `persistence_full.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 174 |
| `ore_full.stderr.log` | 7 | 0 | 0 | 0 | 0 | 0 | — |
| `ore_full.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 148 |
| `ore_full_graphical.stderr.log` | 7 | 0 | 0 | 0 | 0 | 0 | — |
| `ore_full_graphical.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 151 |
| `mvp01_headless.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | — |
| `mvp01_headless.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 31 |
| `mvp01_graphical.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | — |
| `mvp01_graphical.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 38 |
| `tile_budget.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | — |
| `tile_budget.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 28 |
| `regress_chunk_core.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | — |
| `regress_chunk_core.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| `regress_save_native.stderr.log` | 2 | 0 | 0 | 0 | 0 | 0 | — |
| `regress_save_native.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| `regress_save_vecs.stderr.log` | 70 | 0 | 0 | 0 | 0 | 0 | — |
| `regress_save_vecs.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| `regress_ecs_native.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | — |
| `regress_ecs_native.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| `regress_ecs_vecs.stderr.log` | 9 | 0 | 0 | 0 | 0 | 0 | — |
| `regress_ecs_vecs.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

24 份 stdout 日志的 `ERROR` / `WARNING` / `SCRIPT ERROR` / `Parse Error` /
`budget exceeded` / `[FAIL]` 全部为 0。

单元测试脚本（`regress_chunk_core` / `regress_save_*` / `regress_ecs_*`）不打印 `[PASS]` 行，
其断言结果只在 JSON 报告里（`chunk_core_report.json` 12 项、
`save_roundtrip_report_{native,vecs}.json` 各 19 项、`ecs_facade_report_{native,vecs}.json` 各 17 项），
四份 `ok` 均为 `true`。ECS 两份报告由驱动直接写成 `user://ecs_facade_report_<backend>.json`，
批跑脚本里曾按通用名去找而报了两次 `MISSING REPORT`；随后按真实文件名补拷并核对了时间戳与内容，
不是测试失败。

## 2. 反向验证日志（预期变红）

### 2.1 本轮（`counterproof_r3_*`）：前置部分进度规则

把 `elif progress > 0.0 and not prereqs_met(...)` 改成 `elif false and ...`，其余代码不动：

| 日志 | ERROR | WARNING | [FAIL] | [PASS] |
|---|---|---|---|---|
| `counterproof_r3_full.stdout.log` | 0 | 0 | **2** | 164 |
| `counterproof_r3_full.stderr.log` | 3 | 0 | 0 | — |
| `counterproof_r3_broken_locked-partial.stdout.log` | 1 | 0 | **12** | 8 |
| `counterproof_r3_broken_locked-partial.stderr.log` | 0 | 0 | 0 | — |

`counterproof_r3_broken_locked-partial.stdout.log` 的 1 条 `ERROR` 是运行时把 stderr 合流进
同一个文件所致，内容是预期的 WorldSave 拒绝之外的启动报错；对应的 stderr 文件为空。
全量套件红的两条正是：

```
[FAIL] colony_locked_partial_progress_rejected
[FAIL] colony_locked_tiny_progress_rejected
```

正向 `colony_unlocked_prereq_partial_progress_accepted` 在旧行为下仍绿（旧行为更宽松），
所以反证不会误伤边界断言。坏档在旧代码下被接受，`b_error_names_the_rule` 的 detail 是空诊断串，
总分 8/20。

### 2.2 上一轮（`counterproof_r2_*`）：三处复审修复

把"缺键视为 0 秒""锁定节点满进度""签名不含实例与坐标""绘制计数不清零"四种旧行为注回去：

| 日志 | ERROR | WARNING | [FAIL] | [PASS] |
|---|---|---|---|---|
| `counterproof_r2_full.stdout.log` | 0 | 0 | **9** | 154 |
| `counterproof_r2_full.stderr.log` | 3 | 0 | 0 | — |
| `counterproof_r2_broken_missing-progress.stdout.log` | 0 | 0 | **12** | 8 |
| `counterproof_r2_broken_locked-full-progress.stdout.log` | 0 | 0 | **12** | 8 |

红色的正是对应的 9 条断言：

```
[FAIL] colony_missing_progress_deep_drilling
[FAIL] colony_missing_progress_ground_penetrating_scanner
[FAIL] colony_locked_full_progress_rejected
[FAIL] colony_locked_over_progress_rejected
[FAIL] view_signature_distinguishes_slots 1:2:building:1 vs 1:2:building:1
[FAIL] view_a_count drawn=246
[FAIL] view_b_count drawn=250
[FAIL] view_forced_redraw_count drawn=256 buildings=1
[FAIL] place_view_draws_both drawn=6
```

`view_signature_distinguishes_slots` 的 detail 是最直接的证据：旧签名在两个"ID、计数完全相同、
只有坐标不同"的存档上给出同一个字符串 `1:2:building:1`——正是审查指出的碰撞。`drawn=246/250/256`
则是计数只增不清的直接体现。

### 2.3 更上一轮（`counterproof_*`）：重叠与 ID 回退规则

同一手法作用于 `colony_overlap_rejected` / `colony_id_rollback_rejected` / `colony_reject_keeps_state`：

| 日志 | [FAIL] | [PASS] |
|---|---|---|
| `counterproof_full.stdout.log` | **3** | 138 |
| `counterproof_broken_overlap.stdout.log` | **12** | 8 |
| `counterproof_broken_id-rollback.stdout.log` | **12** | 8 |

这三轮分别跑在各自提交的代码上，与 `RUN_HEAD.txt` 不是同一 HEAD，故分开列出。

## 3. 错误分类

### 3.1 基线：插件退出清理（每次运行 1 条，共 24 条）

```
ERROR: Capture not registered: 'beehave'.
   at: unregister_message_capture (core/debugger/engine_debugger.cpp:62)
```

出现在全部 24 次正式运行的 stderr 各 1 条，是 02A 已记录的同一基线，属 Beehave 插件退出路径，
本次未改动插件。

### 3.2 故意注入的保存失败（2 次运行 × 2 份）

```
ERROR: [WorldSave:mvp02c_a_fail] cannot replace user://saves/mvp02c_a_fail/world.json (rename error 1)
```

`c_a_full_headless` / `c_a_full_graphical` 各 1 条，stderr 计数 3 = 1 条注入 + 1 条会话内坏档 +
1 条 Beehave。stdout 先打印 `[EXPECTED_FAILURE_INJECTION]` 标记，对应断言
`fail_save_returns_false`、`fail_buildings_kept`、`fail_colony_still_dirty`、`fail_failure_injected`，
以及解除阻断后的 `fail_retry_ok` / `fail_retry_clears_dirty` / `fail_retry_wrote_colony`。

### 3.3 故意构造的坏档拒绝

**会话内坏档（`c_a_full_*` 各 1 条）**——全量套件把当前槽复制成"重复建筑 ID"的坏档再让控制器
去 `load_slot()`：

```
ERROR: [WorldSave:mvp02c_a_reject] load failed: colony_state is invalid: duplicate building id 'building:1'
```

**启动时坏档（`broken-start` 每次 3 条：WorldSave 拒绝 + 控制器报告加载失败 + 退出基线）**：

```
ERROR: [WorldSave:mvp02c_a_broken] load failed: <诊断串>
ERROR: [ColonyExploration] world not started, save slot could not be loaded: <同一诊断串>
```

九种坏档的实际诊断串（与 `BROKEN_ERROR_HINT` 逐一匹配）：

```
missing colony_state in a version 3 save
colony_state is invalid: duplicate building id 'building:1'
colony_state is invalid: building 'building:2' footprint overlaps 'building:1' at (1,0)
colony_state is invalid: research 'ground_penetrating_scanner' is unlocked without its prerequisite
colony_state is invalid: next_building_id 1 is not ahead of the highest used id 1
colony_state is invalid: underground_deposits must stay empty until MVP-02C-C
colony_state is invalid: research.progress is missing 'ground_penetrating_scanner'
colony_state is invalid: research 'deep_drilling' has full progress but is not unlocked
colony_state is invalid: research 'ground_penetrating_scanner' has progress but its prerequisite is not unlocked
```

### 3.4 02A 既有基线（`persistence_full` 11 条）

与 02A 第三轮同数同因：3 条注入的保存失败 + 7 条刻意的加载失败拒绝 + 1 条 Beehave。本次未改
02A 的断言与注入点，数值不变即可视为无回归。

### 3.5 02B 既有基线（`ore_full` / `ore_full_graphical` 各 7 条）

与 02B 阶段同数同因：4 条刻意构造的坏档拒绝 + 2 条注入的保存失败 + 1 条 Beehave。02B 的驱动
只改了两处"当前版本号"断言（`save_root_version_current`、`migrate_save_is_current`），
其余未动。

### 3.6 vecs 后端的既有报错（`regress_save_vecs` 70 条、`regress_ecs_vecs` 9 条）

```
ERROR: Invalid color name: (0.5156, 0.2, 0.3, 1.0).
ERROR: VortarisECS: component 'UFTint' is already registered.
```

与 02B 阶段数量完全一致（70 / 9），是 vecs 后端的颜色解析与重复注册问题，属既有基线，
本次未触碰 ECS 代码。它们只出现在 `--backend=vecs` 的两份日志里，native 后端为 2 / 1。

## 4. 结论

- 24 次正式运行的 stdout 全部零 `ERROR`、零 `WARNING`、零 `SCRIPT ERROR`、零 `Parse Error`、
  零 `budget exceeded`、零 `[FAIL]`。
- 所有 stderr 的 `ERROR` 都能对应到四类受控来源（Beehave 退出基线、注入的保存失败、构造的坏档、
  vecs 既有报错），没有一条是"跑挂了"。
- `tile_budget` 的 `budget_exceeded=0`、`max_frame_ops=1024`、`queue_remaining=0` 与 02B 一致：
  新增的建筑覆盖层没有进入区块流送的 1024 ops/帧预算，也没有留下未完成队列。
- 三轮反证共出现 2 / 9 / 3 条 `[FAIL]`，以及各轮的 8/20，都是**预期**结果，其 detail 直接对应
  被注回的旧行为；反证结束后代码已还原并重跑全部正式套件。
