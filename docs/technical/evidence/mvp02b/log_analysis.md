# MVP-02B 日志分析

分支：`feat/mvp-02b-surface-ore-loop`
环境：Godot `4.7.2.stable.official.ed1daf0bf` / Windows
方法：每次运行把 stdout 与 stderr 分开保存为 `*.stdout.log` / `*.stderr.log`，逐份统计 `^ERROR:`、`^WARNING:`、`SCRIPT ERROR`、`Parse Error`、`budget exceeded`、`^[FAIL]`。
JSON 报告的 `ok=true` **不**作为日志干净的证据，两者分别核对。

## 1. 逐份计数（stderr，16 次运行）

| 日志 | ERROR | WARNING | SCRIPT ERROR | Parse Error | budget exceeded |
|---|---|---|---|---|---|
| `broken_start_exploration.stderr.log` | 3 | 0 | 0 | 0 | 0 |
| `broken_start_missing-channel.stderr.log` | 3 | 0 | 0 | 0 | 0 |
| `broken_start_ore.stderr.log` | 3 | 0 | 0 | 0 | 0 |
| `mvp01_graphical.stderr.log` | 1 | 0 | 0 | 0 | 0 |
| `mvp01_headless.stderr.log` | 1 | 0 | 0 | 0 | 0 |
| `ore_full.stderr.log` | 7 | 0 | 0 | 0 | 0 |
| `ore_full_graphical.stderr.log` | 7 | 0 | 0 | 0 | 0 |
| `persistence_full.stderr.log` | 11 | 0 | 0 | 0 | 0 |
| `regress_chunk_core.stderr.log` | 1 | 0 | 0 | 0 | 0 |
| `regress_ecs_native.stderr.log` | 1 | 0 | 0 | 0 | 0 |
| `regress_ecs_vecs.stderr.log` | 9 | 0 | 0 | 0 | 0 |
| `regress_save_native.stderr.log` | 2 | 0 | 0 | 0 | 0 |
| `regress_save_vecs.stderr.log` | 70 | 0 | 0 | 0 | 0 |
| `restart_prepare.stderr.log` | 1 | 0 | 0 | 0 | 0 |
| `restart_verify.stderr.log` | 1 | 0 | 0 | 0 | 0 |
| `tile_budget.stderr.log` | 1 | 0 | 0 | 0 | 0 |

16 份 stdout 日志的 `ERROR` / `WARNING` 计数均为 0；全部 16 次运行的 `budget exceeded`、`SCRIPT ERROR`、`Parse Error`、`[FAIL]` 计数均为 0。

## 2. 错误分类

### 2.1 基线：插件退出清理（每次运行 1 条）

```
ERROR: Capture not registered: 'beehave'.
   at: unregister_message_capture (core/debugger/engine_debugger.cpp:62)
```

出现在全部 16 次运行的 stderr 各 1 条，是 02A 已记录的同一基线，属 Beehave 插件退出路径，本次未改动插件。

### 2.2 故意注入的保存失败（`ore_full`、`ore_full_graphical` 各 1 条）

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

## 3. 结论

- 本轮新增代码产生的 `ERROR` 全部落在 2.2 / 2.3 两类**受控注入**里，每条都能在 stdout 找到对应的 `[EXPECTED_FAILURE_INJECTION]` 标记或“必须失败”的断言。
- 没有 `SCRIPT ERROR`、`Parse Error`、`budget exceeded`，也没有任何 `[FAIL]`。
- 首次运行确实产生过 `Parse Error`（`tile_id_at_world()` 参数数量）与 17 项因 JSON 数字类型导致的失败，修复后上述 16 次运行才重新取证；这些中间状态未纳入本目录，避免把失败日志当作最终证据。
