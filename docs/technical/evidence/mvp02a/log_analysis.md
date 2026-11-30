# MVP-02A 日志分析

代码提交：`8772c53`（原始实现）、`624a211`（槽隔离修复 + 测试 11）、`9a559f4`（第二轮的坏档严格化与 fail-closed 修复，对应 `mvp02a-persistence-foundation.md` 第 9 节）、第三轮坐标校验收紧（对应第 10 节）
环境：Godot 4.7.2-stable.official.ed1daf0bf / Windows
方法：每次运行把 stdout 与 stderr 分开保存为 `*.stdout.log` / `*.stderr.log`，逐份统计 `^ERROR:`、`^WARNING:`、`SCRIPT ERROR`、`Parse Error`、`budget exceeded`、`^[FAIL]`。
JSON 报告的 `ok=true` 不作为日志干净的证据，两者分别核对。

## 1. 逐份计数

| 日志 | ERROR | WARNING | SCRIPT ERROR | Parse Error | budget exceeded | FAIL |
|---|---|---|---|---|---|---|
| `persistence_full.stderr.log` | 11 | 0 | 0 | 0 | 0 | 0 |
| `persistence_full.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |
| `restart_prepare.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `restart_verify.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `broken_start_chunk.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 |
| `broken_start_version.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 |
| `broken_start_json.stderr.log` | 4 | 0 | 0 | 0 | 0 | 0 |
| `tile_budget.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `regress_chunk_core.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `regress_save_native.stderr.log` | 2 | 0 | 0 | 0 | 0 | 0 |
| `regress_save_vecs.stderr.log` | 70 | 0 | 0 | 0 | 0 | 0 |
| `regress_ecs_native.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `regress_ecs_vecs.stderr.log` | 9 | 0 | 0 | 0 | 0 | 0 |
| `mvp01_headless.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `mvp01_graphical.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |

所有 stdout 日志的 `ERROR` / `WARNING` 计数均为 0；全部 14 次运行的 `budget exceeded`、`SCRIPT ERROR`、`Parse Error`、`[FAIL]` 计数均为 0。

## 2. 错误分类

### 2.1 每次运行都会出现的 Beehave 报错（历史遗留，未修）

```
ERROR: Capture not registered: 'beehave'.
   at: unregister_message_capture (core/debugger/engine_debugger.cpp:62)
```

每次 Godot 退出时出现 1 条，出现在全部 14 次运行中，是上表计数的**基线**。MVP-01 第三轮历史日志（`docs/technical/evidence/mvp01/third_round/*.stderr`/`*.log`）同样存在，属插件退出清理路径，非本次改动引入，本次未修改插件。

### 2.2 故意注入的保存失败（仅 `persistence_full`，共 3 条）

```
[EXPECTED_FAILURE_INJECTION] world.json replaced by a directory; the next WorldSave error is deliberate
ERROR: [WorldSave:mvp02a_fail] cannot replace user://saves/mvp02a_fail/world.json (rename error 1)     ← 测试 8
ERROR: [WorldSave:mvp02a_iso_c] cannot replace user://saves/mvp02a_iso_c/world.json (rename error 1)   ← 测试 11 当前槽阻断
ERROR: [WorldSave:mvp02a_rb_y] cannot replace user://saves/mvp02a_rb_y/world.json (rename error 1)     ← 测试 12 目标槽阻断
```

三处 stdout 的标记行都先于报错输出。对应断言：`save_slot` 返回 `false`、dirty/会话状态保留、无 `.tmp` 残留、恢复可写后重试成功；测试 11 额外断言切换中止且 `session_slot` 不变；测试 12 额外断言 provider 与迷雾回滚。

### 2.3 故意注入的加载失败（共 7 条 `persistence_full` + 1 条 `regress_save_native`）

第二轮起 `WorldSave._load_fail()` 对所有加载失败 `push_error`，因此“刻意的坏档”现在也会留下 ERROR 行。每条都有对应的 stdout 标记：

| 日志 | 报错 | 来源 |
|---|---|---|
| `persistence_full` | `[WorldSave:mvp02a_gen_missing] load failed: missing generator_version` | 测试 9 |
| `persistence_full` | `[WorldSave:mvp02a_gen_stale] load failed: generator version mismatch: 999 (expected 1)` | 测试 9 |
| `persistence_full` | `[WorldSave:mvp02a_iso_bad] load failed: version mismatch: 99 (expected 1)` | 测试 11 目标槽不可读 |
| `persistence_full` | `[WorldSave:mvp02a_strict_bad] load failed: modified_chunks[1] does not decode into a 32x32 chunk`（出现 2 次：一次验证拒绝，一次验证拒绝后不覆盖已 stage 的状态） | 测试 13 |
| `persistence_full` | `[WorldSave:mvp02a_strict_dup] load failed: duplicate chunk record: 1,1` | 测试 13 |
| `persistence_full` | `[WorldSave:mvp02a_strict_frac] load failed: modified_chunks[1] does not decode into a 32x32 chunk`（坐标 `[1.5,-2]`，第三轮新增） | 测试 13 |
| `regress_save_native` / `_vecs` | `[WorldSave:version_mismatch] load failed: version mismatch: 999 (expected 1)` | `test_save_roundtrip.gd` 的 `version_guard` |

### 2.4 坏档启动（三个独立进程，均为刻意制造）

| 日志 | ERROR | 内容 |
|---|---|---|
| `broken_start_chunk` | 3 | `WorldSave` 报告 `modified_chunks[1] does not decode into a 32x32 chunk`；`ColonyExploration` 报告 `world not started, save slot could not be loaded`；Beehave |
| `broken_start_version` | 3 | 同上结构，原因为 `generator version mismatch: 999 (expected 1)` |
| `broken_start_json` | 4 | 额外多出 1 条引擎层 `Parse JSON failed. Error at line 0: Expected key`，因为文件本身就是非 JSON 文本；其余同上 |

这三种 `ERROR` 是**修复目标本身**：读档失败必须可见，而不是静默开局。

### 2.5 VECS 插件层报错（历史遗留，未修）

- `regress_save_vecs`：70 条 = 69 条 `Invalid color name` / `component 'SPxxx' is already registered` + 1 条 Beehave。
- `regress_ecs_vecs`：9 条 = 8 条同类报错 + 1 条 Beehave。

对照证据：MVP-01 第三轮历史日志 `docs/technical/evidence/mvp01/third_round/regress_save_vecs.log` 同样是 69 条 `^ERROR:`，说明本轮没有新增也没有减少。

## 3. 与本次改动的关系

- 本轮新增代码产生的新 `ERROR` 全部落在 2.2 / 2.3 / 2.4 三类**受控注入**里，每一条都能在 stdout 找到 `[EXPECTED_FAILURE_INJECTION]` 标记（2.4 由 `--uf-broken-kind` 参数显式制造）。
- 全部日志 `budget exceeded` 为 0，`SCRIPT ERROR` / `Parse Error` 为 0，`WARNING` 为 0。
- 所有 `[FAIL]` 行计数为 0。
- 剩余 `ERROR` 只有两类历史来源：Beehave 退出清理、VECS 插件层。均已在 `docs/technical/mvp02a-persistence-foundation.md` 第 5 节列为未解决问题，没有声称已修复。
- 一个必须说清的点：`_load_fail()` 的 `push_error` 会让正常流程中“探测某个槽是否存在”也留下 ERROR 行。这是刻意选择——宁可日志偏吵，也不让坏档无声通过。
