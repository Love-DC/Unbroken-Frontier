# MVP-02A 日志分析

代码提交：`8772c53`（原始实现）、`624a211`（槽隔离修复 + 测试 11）
环境：Godot 4.7.2-stable.official.ed1daf0bf / Windows
方法：每次运行把 stdout 与 stderr 分开保存为 `*.stdout.log` / `*.stderr.log`，逐份统计 `^ERROR:`、`^WARNING:`、`SCRIPT ERROR`、`Parse Error`、`budget exceeded`、`^[FAIL]`。
JSON 报告的 `ok=true` 不作为日志干净的证据，两者分别核对。

## 1. 逐份计数

| 日志 | ERROR | WARNING | SCRIPT ERROR | Parse Error | budget exceeded | FAIL |
|---|---|---|---|---|---|---|
| `persistence_full.stderr.log` | 3 | 0 | 0 | 0 | 0 | 0 |
| `persistence_full.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |
| `restart_prepare.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `restart_prepare.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |
| `restart_verify.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `restart_verify.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |
| `regress_tile_budget.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `regress_tile_budget.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |
| `regress_chunk_core.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `regress_chunk_core.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |
| `regress_save_native.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `regress_save_native.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |
| `regress_save_vecs.stderr.log` | 69 | 0 | 0 | 0 | 0 | 0 |
| `regress_save_vecs.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |
| `regress_ecs_native.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `regress_ecs_native.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |
| `regress_ecs_vecs.stderr.log` | 9 | 0 | 0 | 0 | 0 | 0 |
| `regress_ecs_vecs.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |
| `mvp01_headless.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `mvp01_headless.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |
| `mvp01_graphical.stderr.log` | 1 | 0 | 0 | 0 | 0 | 0 |
| `mvp01_graphical.stdout.log` | 0 | 0 | 0 | 0 | 0 | 0 |

## 2. 错误分类

### 2.1 每次运行都会出现的 Beehave 报错（历史遗留，未修）

```
ERROR: Capture not registered: 'beehave'.
   at: unregister_message_capture (core/debugger/engine_debugger.cpp:62)
```

每次 Godot 退出时出现 1 条，出现在全部 11 次运行中。MVP-01 第三轮历史日志（`docs/technical/evidence/mvp01/third_round/*.stderr`/`*.log`）同样存在，属插件退出清理路径，非本次改动引入，本次未修改插件。

### 2.2 故意注入的保存失败（仅 `persistence_full`，共 2 条）

```
[EXPECTED_FAILURE_INJECTION] world.json replaced by a directory; the next WorldSave error is deliberate
ERROR: [WorldSave:mvp02a_fail] cannot replace user://saves/mvp02a_fail/world.json (rename error 1)
```

来自测试 8。stdout 的标记行先于报错输出，说明这是受控注入而非偶发故障。测试同时断言：`save_slot` 返回 `false`、dirty 标记保留、会话仍持有该块、无 `.tmp` 残留、恢复可写后重试成功。

```
[EXPECTED_FAILURE_INJECTION] current slot world.json replaced by a directory; the next WorldSave error is deliberate
ERROR: [WorldSave:mvp02a_iso_c] cannot replace user://saves/mvp02a_iso_c/world.json (rename error 1)
```

来自测试 11 的“当前槽写盘被阻断”分支。断言切换中止、`session_slot` 不变、`last_switch_error` 含 `could not be saved`。

目标槽读盘失败（`version=99`）不产生 `ERROR`：`load_world()` 以错误字典返回，不 `push_error`，因此日志中只体现为一条 `[PASS]` 细节。

### 2.3 VECS 插件层报错（历史遗留，未修）

- `regress_save_vecs`：69 条，内容为 `Invalid color name: (…)` 与 `VortarisECS: component 'SPxxx' is already registered.`
- `regress_ecs_vecs`：9 条 = 8 条同类报错 + 1 条 Beehave。

对照证据：MVP-01 第三轮历史日志 `docs/technical/evidence/mvp01/third_round/regress_save_vecs.log` 同样是 69 条 `^ERROR:`，说明本轮没有新增也没有减少。

## 3. 与本次改动的关系

- 本次新增代码没有产生非预期 `ERROR` 或任何 `WARNING`。
- 全部日志 `budget exceeded` 为 0，`SCRIPT ERROR` / `Parse Error` 为 0。
- 所有 `[FAIL]` 行计数为 0。
- 上述 `ERROR` 只有三类来源：Beehave 退出清理（历史）、两处故意注入的保存失败（受控）、VECS 插件层（历史）。均已在 `docs/technical/mvp02a-persistence-foundation.md` 第 5 节列为未解决问题，没有声称已修复。
