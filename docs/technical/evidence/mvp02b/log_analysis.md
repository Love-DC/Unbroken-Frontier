# MVP-02B 日志分析

分支：`feat/mvp-02b-surface-ore-loop`
运行 HEAD：`ae2d23c9a7063ae25067ab6ef540f553b14dd2ff`（见 `RUN_HEAD.txt`）
环境：Godot `4.7.2.stable.official.ed1daf0bf` / Windows
方法：每次运行把 stdout 与 stderr 分开保存为 `*.stdout.log` / `*.stderr.log`，逐份统计 `^ERROR:`、`^WARNING:`、`SCRIPT ERROR`、`Parse Error`、`budget exceeded`、`^[FAIL]`。
JSON 报告的 `ok=true` **不**作为日志干净的证据，两者分别核对。

## 1. 逐份计数（18 次运行）

| 日志 | ERROR | WARNING | SCRIPT ERROR | Parse Error | budget exceeded | [FAIL] | [PASS] |
|---|---|---|---|---|---|---|---|
| `broken_start_exploration.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | 17 |
| `broken_start_missing-channel.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | 17 |
| `broken_start_ore.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 | 17 |
| `counterproof_full.stderr.log` | 7 | 0 | 0 | 0 | 0 | **1** | 147 |
| `counterproof_verify.stderr.log` | 1 | 0 | 0 | 0 | 0 | **2** | 8 |
| `mvp01_graphical.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | 38 |
| `mvp01_headless.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | 31 |
| `ore_full.stderr.log` | 7 | 0 | 0 | 0 | 0 | 0 | 148 |
| `ore_full_graphical.stderr.log` | 7 | 0 | 0 | 0 | 0 | 0 | 151 |
| `persistence_full.stderr.log` | 11 | 0 | 0 | 0 | 0 | 0 | 174 |
| `regress_chunk_core.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | 12 |
| `regress_ecs_native.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | 17 |
| `regress_ecs_vecs.stderr.log` | 9 | 0 | 0 | 0 | 0 | 0 | 17 |
| `regress_save_native.stderr.log` | 2 | 0 | 0 | 0 | 0 | 0 | 14 |
| `regress_save_vecs.stderr.log` | 70 | 0 | 0 | 0 | 0 | 0 | 14 |
| `restart_prepare.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | 9 |
| `restart_verify.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | 10 |
| `tile_budget.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 | 28 |

18 份 stdout 日志的 `ERROR` / `WARNING` 计数均为 0。16 次正式运行的 `budget exceeded`、`SCRIPT ERROR`、`Parse Error`、`[FAIL]` 计数全部为 0；`counterproof_*` 两份是**故意注回旧行为**的反向验证，`[FAIL]` 是预期结果，详见第 3 节。

单元测试脚本（`regress_chunk_core` / `regress_save_*` / `regress_ecs_*`）不打印 `[PASS]` 行，其 `[PASS]` 列等于 JSON 报告里的检查项数。

## 2. 错误分类

### 2.1 基线：插件退出清理（每次运行 1 条）

```
ERROR: Capture not registered: 'beehave'.
   at: unregister_message_capture (core/debugger/engine_debugger.cpp:62)
```

出现在全部 18 次运行的 stderr 各 1 条，是 02A 已记录的同一基线，属 Beehave 插件退出路径，本次未改动插件。

### 2.2 故意注入的保存失败（`ore_full`、`ore_full_graphical`、`counterproof_full` 各 1 条）

```
[EXPECTED_FAILURE_INJECTION] slot mvp02b_ore world.json replaced by a directory; the next save error is deliberate
ERROR: [WorldSave:mvp02b_ore] cannot replace user://saves/mvp02b_ore/world.json (rename error 1)
```

stdout 的标记行先于报错输出。对应断言：`save_failure_returns_false`、`save_failure_keeps_memory`、`save_failure_keeps_dirty`，以及解除阻断后 `save_retry_ok` / `save_retry_written`。

### 2.3 故意构造的坏档拒绝（`ore_full` 5 条、`broken_start_*` 各 3 条）

`ore_full`：

```
[WorldSave:mvp02b_corrupt] load failed: modified_chunks[0] does not decode into a 32x32 chunk with resources   ← v2 缺通道
[WorldSave:mvp02b_corrupt] load failed: missing surface_resource_generator_version in a version 2 save           ← v2 缺资源版本
[WorldSave:mvp02b_corrupt] load failed: exploration version 3.0 != 2                                            ← 探索子版本超前
[WorldSave:mvp02b_corrupt] load failed: modified_chunks[0] does not decode into a 32x32 chunk with resources   ← 非法矿种 ID
[WorldSave:mvp02b_reject_state] load failed: modified_chunks[0] does not decode into a 32x32 chunk with resources ← 失败加载不污染已 stage 的会话
```

`broken_start_*`（三个独立进程，各 3 条，内容为同一诊断串重复出现在 autoload、`load_failed`、`save` 拒绝三处）：

```
[WorldSave:mvp02b_broken] load failed: modified_chunks[0] does not decode into a 32x32 chunk with resources   (ore / missing-channel)
[WorldSave:mvp02b_broken] load failed: exploration version 3.0 != 2                                            (exploration)
```

### 2.4 02A 既有基线（`persistence_full` 11 条）

与 02A 第三轮同数同因：3 条注入的保存失败 + 7 条刻意的加载失败拒绝 + 1 条 Beehave。本次未改 02A 的断言与注入点，数值不变即可视为无回归。

### 2.5 vecs 后端的既有报错

```
ERROR: Invalid color name: (0.0, 0.2, 0.3, 1.0).   ← regress_save_vecs 共 70 条
```

02A 阶段同一脚本同样为 70 条，属 vecs 后端把 `Color` 当字符串解析的既有行为，与本次改动无关；native 后端同一脚本仅 2 条（1 条 Beehave + 1 条既有）。

## 3. 反向验证（`counterproof_*`）

`counterproof_*` 不是正式套件，而是“测试是否真的能抓住回归”的证据：把本轮修复的两处 `apply_exploration` 临时删掉（注回旧行为），重跑同样的入口，期望变红。

| 运行 | 结果 | 失败断言 |
|---|---|---|
| `counterproof_verify` | 8/10，`ok=false` | `verify_exploration_memory_restored {tile:(128,128), state:0, memory:{ore_id:0, ore_remaining:0, ground_id:0, ground_count:0}}`；`verify_explored_ore_renders_from_memory none` |
| `counterproof_full` | 147/148，`ok=false` | `load_slot_restores_exploration saved=323 restored=308` |

含义：没有修复时，远离出生点的 `(128,128)` 直接退回 `UNEXPLORED`、记忆为空、覆盖层不绘制；`load_slot` 也无法把清空后的探索状态补回（只剩流送过程中新看到的 308 格，少于存档的 323 格）。

两份日志各 1 条 Beehave 基线和 1 条注入的保存失败（`counterproof_full` 与正式 `ore_full` 同为 7 条 `ERROR`，来源相同）。验证结束后代码已 `git checkout` 还原，随后 16 次正式运行全部在修复后的代码上重新执行。

## 4. 结论

- 本轮新增代码产生的 `ERROR` 全部落在 2.2 / 2.3 两类**受控注入**里，每条都能在 stdout 找到对应的 `[EXPECTED_FAILURE_INJECTION]` 标记或“必须失败”的断言。
- 16 次正式运行没有 `SCRIPT ERROR`、`Parse Error`、`budget exceeded`，也没有任何 `[FAIL]`；两份反向验证日志的 `[FAIL]` 是设计目标。
- 历史中间态（早期 `Parse Error`、JSON 数字类型导致的 17 项失败）未纳入本目录，避免把失败日志当作最终证据；相关缺陷与修复记录在 `docs/technical/mvp02b-surface-ore-loop.md` 第 4 节。
